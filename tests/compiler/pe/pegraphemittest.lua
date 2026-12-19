-- The graph stage's route to machine code (nupp.compiler.pe.graphstage):
-- `emit` lowers a handler-ABI graph through the owned backend straight to
-- ARM64 words, and `place` binds the calls of that code where it is put.
-- The graph here is built by hand, so nothing is derived or run:
-- pegraphstagetest runs emitted code against the interpreter.
local test = require("assert")
local graph = require("nupp.compiler.vm.graph")
local graphstage = require("nupp.compiler.pe.graphstage")
local arm = require("nupp.compiler.s0.arm64")
local M = {}

local CHARGE = "nupp.runtime.core.guestops.charge"
local DISPATCH = 64
local TARGET = {machine = graphstage.MACHINE, dispatch = DISPATCH}
-- `bl` with no displacement, and `br xN`, `blr xN` and `ret xN` with the
-- register cleared.
local BL, BR, BLR, RET = 0x94000000, 0xd61f0000, 0xd63f0000, 0xd65f0000
local REGISTER = 0xfffffc1f

-- A handler that calls `charge` with its context and frame. Where the call
-- answers a word that is not zero it dispatches at the instruction after
-- its own; otherwise it calls again and enters the code at the address in
-- its third argument. Answers the graph and the callee's declaration.
local function handler()
    local g = graph.newNative({"voidptr", "voidptr", "voidptr", "voidptr", "voidptr", "voidptr"}, "uint64", "handler")
    local declaration = {
        moduleName = "nupp.runtime.core.guestops",
        name = "charge",
        params = {"voidptr", "voidptr"},
        result = "uint64",
        abi = "leaf",
        source = {path = "src/nupp/runtime/core/guestops.nupp", module = "nupp.runtime.core.guestops", name = "charge"}
    }

    local function emit(b, op, args, kind)
        return graph.emitNative(g, b, op, args, kind)
    end

    local entry, continues, enters = graph.block(g), graph.block(g), graph.block(g)
    local charged = emit(entry, "NativeLeafCall", {declaration, 5, 6}, "uint64")
    local zero = emit(entry, "NativeConstant", {"0"}, "uint64")
    entry.term = {
        kind = "branch",
        value = emit(entry, "NativeICmp", {charged, zero, "~="}, "boolean"),
        edges = {{target = continues.id, args = {}}, {target = enters.id, args = {}}},
        pos = 0
    }
    local address = emit(continues, "NativeAddress", {1}, "uint64")
    local step = emit(continues, "NativeConstant", {"16"}, "uint64")
    local following = emit(continues, "NativePointer", {emit(continues, "IAdd", {address, step}, "uint64")}, "voidptr")
    continues.term = {kind = "dispatch", args = {following, 2, 3, 4, 5, 6}, edges = {}, pos = 0}
    emit(enters, "NativeLeafCall", {declaration, 5, 6}, "uint64")
    enters.term = {kind = "enter", args = {3, 1, 2, 3, 4, 5, 6}, edges = {}, pos = 0}
    graph.verify(g)

    return g, declaration
end

local function count(words, pattern)
    local found = 0
    for _, word in ipairs(words) do
        found = found + (word & REGISTER == pattern and 1 or 0)
    end

    return found
end

function M.aHandlerGraphIsEmittedAsCodeWithItsCallsByName()
    local g, declaration = handler()
    local code = graphstage.emit(g, TARGET)
    test(#code.words > 0, "code")
    for at, word in ipairs(code.words) do
        test(math.type(word) == "integer" and word >= 0 and word <= 0xffffffff, "word " .. at .. " is a word")
    end
    test(code.frameBytes >= 0 and code.frameBytes % 16 == 0, "an aligned arena frame")
    test.eq(#code.calls, 2, "one relocation for each call")
    for _, call in ipairs(code.calls) do
        test.eq(call.name, CHARGE)
        test.eq(code.words[call.word], BL, "a call is a bl with no displacement")
    end
    -- The handler leaves by its dispatch and its entry, each a tail branch
    -- through a register; it returns to nothing and calls only by name.
    test.eq(count(code.words, BR), 2, "the dispatch and the entry")
    test.eq(count(code.words, RET), 0, "a handler does not return")
    test.eq(count(code.words, BLR), 0, "no call through a register")
    -- The graph is the caller's still.
    test(g.blocks[1].args[1][1] == declaration, "the graph keeps its declaration")
    graph.verify(g)
end

function M.anX64HandlerBindsTheSameRuntimeCalls()
    local x64 = require("nupp.compiler.s0.x64code")
    local encoding = require("nupp.compiler.s0.x64")
    local g = handler()
    local sys = graphstage.emit(g, {machine = graphstage.X86_64, dispatch = DISPATCH})
    local win = graphstage.emit(g, {machine = graphstage.X86_64, dispatch = DISPATCH, windows = true})
    test.eq(sys.bytes, win.bytes, "an internal handler has the same entry and calls on both targets")
    test.eq(sys.frameBytes % 16, 0)
    test.eq(#sys.calls, 2)
    for _, call in ipairs(sys.calls) do
        test.eq(call.name, CHARGE)
        test.eq(sys.bytes:sub(call.offset + 1, call.offset + 4), "\0\0\0\0")
    end
    local address, callee = 0x1000, 0x1100
    local bound = graphstage.placeX64(sys, address, {[CHARGE] = callee})
    local limit = graphstage.extent(sys, 1)
    test.eq(#bound % 4, 0)
    test(#bound <= limit)
    test.eq(bound:sub(1, #sys.bytes), x64.place(sys, address, {[CHARGE] = callee}))
    for _, call in ipairs(sys.calls) do
        local expected = encoding.relative32("", callee - address - call.offset - 4)
        test.eq(bound:sub(call.offset + 1, call.offset + 4), expected)
    end
end

function M.anX64TailCallRestoresRegistersBeforeReusingTheArgumentArea()
    local reader = require("nupp.compiler.s0.reader")
    local selector = require("nupp.compiler.s0.x64select")
    local x64 = require("nupp.compiler.s0.x64")
    local f = reader.read(
        [[
function %forward(i64, i64) -> i64 tail {
    sig0 = (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail
    fn0 = %target sig0
block0(v0:i64, v1:i64):
    v2 = iconst.i64 10
    v3 = iconst.i64 20
    v4 = iconst.i64 30
    v5 = iconst.i64 40
    return_call fn0(v0, v1, v2, v3, v4, v5, v2, v3, v4, v5)
}
function %target(i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail {
block0(v0:i64, v1:i64, v2:i64, v3:i64, v4:i64, v5:i64, v6:i64, v7:i64, v8:i64, v9:i64):
    return v9
}
]]
    )[1]
    for _, systemV in ipairs({true, false}) do
        local emitted = selector.run(f, systemV)
        local restore = x64.memory(64, "\x8b", 3, 15, 16)
        local overwrite = x64.memory(64, "\x89", 10, 15, 16)
        local read = assert(emitted.bytes:find(restore, 1, true), "restore RBX from the arena")
        local write = assert(emitted.bytes:find(overwrite, 1, true), "reuse the same word for the seventh argument")
        test(read < write, "the outgoing argument cannot overwrite the saved register")
    end
end

function M.x64FloatScratchKeepsOutgoingArgumentsLive()
    local target = require("nupp.compiler.s0.x64target")
    for _, systemV in ipairs({true, false}) do
        local registers = target.allocator(systemV)
        local copy = target.FLOAT_COPY + 65
        for _, argument in ipairs(registers.floatArguments) do
            test(argument ~= copy, "copying a spill must preserve each outgoing argument")
            test(argument ~= registers.scratchFloat, "breaking a move cycle must preserve each outgoing argument")
        end
        for _, allocated in ipairs(registers.floatRegisters) do
            test(allocated ~= copy, "copying a spill must preserve allocated values")
        end
    end
end

function M.x64KeepsAHotFloatInARegisterAcrossAnInternalCall()
    local reader = require("nupp.compiler.s0.reader")
    local selector = require("nupp.compiler.s0.x64select")
    local x64 = require("nupp.compiler.s0.x64")
    local target = require("nupp.compiler.s0.x64target")
    local check = require("nupp.compiler.s0.allocationcheck")

    local function read()
        return reader.read(
            [[
function %sumAfterCall(f64, f64) -> f64 tail {
    sig0 = (f64) -> f64 tail
    fn0 = %callee sig0
block0(v0: f64, v1: f64):
    v2 = call fn0(v0)
    v3 = fadd v2, v1
    v4 = fadd v3, v1
    v5 = fadd v4, v1
    return v5
}
function %callee(f64) -> f64 tail {
block0(v0: f64):
    return v0
}
]]
        )[1]
    end

    for _, systemV in ipairs({false, true}) do
        local f = read()
        local a = selector.allocateRegisters(f, systemV)
        local registers = target.allocator(systemV)
        registers.saveAcrossCalls = true
        test(check.run(f, registers, a))
        test(a.location[2] >= 65, "the live float keeps an XMM register")
        test.eq(a.acrossInternal[2], true, "the incoming float is live across the call")
        test(a.saveSlot[2] > 0, "preserve the caller-saved float in the arena")
        test.eq(a.saveSlot[3], 0, "the return value does not cross the call")
        local selected = selector.run(f, systemV, a)
        local baseline = read()
        local spilled = selector.allocateRegisters(baseline, systemV, false)
        test(spilled.location[2] < 0, "the old policy spills the float throughout the function")
        test.eq(selected.callSavePairs, 1)
        test.eq(selector.run(baseline, systemV, spilled).callSavePairs, 0)
        local reg = target.register(a.location[2])
        local offset = 16 + (a.saveSlot[2] - 1) * 8
        local save = x64.memory(32, "\x0f\x11", reg, target.ARENA, offset, "\xf2")
        local reload = x64.memory(32, "\x0f\x10", reg, target.ARENA, offset, "\xf2")
        local call = selected.calls[1].offset
        local storeAt = assert(selected.bytes:find(save, 1, true), "save the register directly to its slot")
        local loadAt = assert(selected.bytes:find(reload, 1, true), "reload directly into the live register")
        test(storeAt < call and call < loadAt, "the call separates the save and reload")
    end
end

function M.anX64AtomicLoadAndCompareAndSwapNeedNoRuntimeSymbol()
    local reader = require("nupp.compiler.s0.reader")
    local selector = require("nupp.compiler.s0.x64select")
    local f = reader.read(
        [[
function %atomic(i64, i64, i64) -> i64 tail {
    sig0 = (i64, i64) -> i64 system_v
    sig1 = (i64, i64, i64, i64) -> i64 system_v
    fn0 = %load sig0
    fn1 = %compareAndSwap sig1
block0(v0:i64, v1:i64, v2:i64):
    v3 = call fn0(v0, v1)
    v4 = call fn1(v0, v1, v3, v2)
    return v4
}
]]
    )[1]
    f.importNames[1], f.importNames[2] = "routine\0atomicload", "routine\0atomiccas"
    for _, systemV in ipairs({true, false}) do
        local emitted = selector.run(f, systemV)
        local load = systemV and "\x48\x8b\x04\x37" or "\x48\x8b\x04\x11"
        local cas = systemV and "\xf0\x48\x0f\xb1\x0c\x37" or "\xf0\x4c\x0f\xb1\x0c\x11"
        test.eq(#emitted.calls, 0, "atomics need no platform linker symbol")
        test(emitted.bytes:find(load, 1, true), "load the word at base plus offset")
        test(emitted.bytes:find(cas, 1, true), "replace the word with a locked compare-and-swap")
    end
end

function M.anX64WideLoadAndBitcastKeepTheirResultWidths()
    local reader = require("nupp.compiler.s0.reader")
    local selector = require("nupp.compiler.s0.x64select")
    local f = reader.read(
        [[
function %narrow(i64) -> i64 tail {
block0(v0:i64):
    v1 = uload64.i8 v0
    v2 = uextend.i64 v1
    v3 = bitcast.i64 v2
    return v3
}
]]
    )[1]
    local emitted = selector.run(f, true).bytes
    test(emitted:find("\x0f\xb6\xc0", 1, true), "zero-extend the low byte of the loaded word")
    test(not emitted:find("\x0f\x7e", 1, true), "the integer bitcast stays in the integer bank")
end

function M.anX64BranchKeepsComparisonResultsOnlyWhenTheyAreUsed()
    local reader = require("nupp.compiler.s0.reader")
    local selector = require("nupp.compiler.s0.x64select")
    local functions = reader.read(
        [[
function %single(i64, i64) -> i64 tail {
block0(v0:i64, v1:i64):
    v2 = icmp eq v0, v1
    brif v2, block1(v0), block2(v1)
block1(v3:i64):
    return v3
block2(v4:i64):
    return v4
}
function %shared(i64, i64) -> i64 tail {
block0(v0:i64, v1:i64):
    v2 = icmp eq v0, v1
    brif v2, block1(v2), block2(v1)
block1(v3:i8):
    v5 = uextend.i64 v3
    return v5
block2(v4:i64):
    return v4
}
]]
    )
    local materialize = "\x0f\x94"
    test(not selector.run(functions[1], true).bytes:find(materialize, 1, true), "the branch can use the flags")
    test(selector.run(functions[2], true).bytes:find(materialize, 1, true), "the edge still needs the boolean")
end

function M.anX64AllocationKeepsValuesLiveThroughNestedLoops()
    local paths = require("helpers.paths")
    local reader = require("nupp.compiler.s0.reader")
    local checker = require("nupp.compiler.s0.allocationcheck")
    local selector = require("nupp.compiler.s0.x64select")
    local target = require("nupp.compiler.s0.x64target")
    local cases = dofile(paths.tests .. "/core/s0/cases.lua")({arm = arm})
    local source
    for _, case in ipairs(cases) do
        if case.name == "ssum" then
            source = case.text
            break
        end
    end
    local f = reader.read(assert(source, "missing scalar sum fixture"))[1]
    for _, systemV in ipairs({true, false}) do
        local allocation = selector.allocateRegisters(f, systemV)
        test(checker.run(f, target.allocator(systemV), allocation))
    end
end

function M.theSameGraphAndTargetEmitTheSameCode()
    local g = handler()
    local first, second = graphstage.emit(g, TARGET), graphstage.emit(g, TARGET)
    test.eq(#first.words, #second.words)
    for at, word in ipairs(first.words) do
        test.eq(second.words[at], word, "word " .. at)
    end
    -- The dispatch reads the table where the target's context holds it.
    local moved = graphstage.emit(g, {machine = graphstage.MACHINE, dispatch = DISPATCH + 8})
    local differing = 0
    for at, word in ipairs(first.words) do
        differing = differing + (moved.words[at] ~= word and 1 or 0)
    end
    test.eq(#moved.words, #first.words)
    test.eq(differing, 1, "one word holds where the dispatch table is")
end

function M.emitTimesItsPassesAndRefusesAnotherMachine()
    local g = handler()
    local phases = {}
    graphstage.emit(g, TARGET, phases)
    for _, pass in ipairs({"lower", "allocate", "select"}) do
        test(type(phases[pass]) == "number" and phases[pass] >= 0, pass .. " is timed")
    end
    local ok, err = pcall(graphstage.emit, g, {machine = "riscv64", dispatch = DISPATCH})
    test(not ok and tostring(err):find("no code for machine riscv64", 1, true), tostring(err))
end

function M.placedCodeCallsItsCalleesWhereTheyAre()
    local code = graphstage.emit(handler(), TARGET)
    local codeAt, callee = 0x10000, 0x24000
    local placed = graphstage.place(code, codeAt, {[CHARGE] = callee})
    test.eq(#placed, #code.words, "a callee in reach needs no veneer")
    local bound = {}
    for _, call in ipairs(code.calls) do
        bound[call.word] = true
        test.eq(placed[call.word], arm.bl(callee - (codeAt + (call.word - 1) * 4)), "a call reaches its callee")
    end
    for at, word in ipairs(code.words) do
        test(bound[at] or placed[at] == word, "word " .. at .. " is as emitted")
    end
    test.eq(code.words[code.calls[1].word], BL, "placing leaves the emitted code as it was")
    local ok, err = pcall(graphstage.place, code, codeAt, {})
    test(not ok and tostring(err):find("an unbound callee " .. CHARGE, 1, true), tostring(err))
end

function M.aCalleeOutOfReachIsCalledThroughOneVeneer()
    local code = graphstage.emit(handler(), TARGET)
    local codeAt, callee = 0x10000, 0x7ffe12345678
    local placed = graphstage.place(code, codeAt, {[CHARGE] = callee})
    local veneer = #code.words
    test.eq(#placed, veneer + 5, "one veneer for the two calls")
    for _, call in ipairs(code.calls) do
        test.eq(placed[call.word], arm.bl((veneer - (call.word - 1)) * 4), "a far call goes to the veneer")
    end
    test.eq(placed[veneer + 1], arm.movz(64, 16, callee & 0xffff, 0))
    for half = 1, 3 do
        test.eq(placed[veneer + 1 + half], arm.movk(64, 16, (callee >> (half * 16)) & 0xffff, half))
    end
    test.eq(placed[veneer + 5], BR | 16 << 5, "the veneer branches through x16")
end

function M.allocationKeepsValuesLiveThroughNestedLoopsWhileSpilling()
    local paths = require("helpers.paths")
    local reader = require("nupp.compiler.s0.reader")
    local allocate = require("nupp.compiler.s0.allocate")
    local checker = require("nupp.compiler.s0.allocationcheck")
    local cases = dofile(paths.tests .. "/core/s0/cases.lua")({arm = arm})
    local source
    for _, case in ipairs(cases) do
        if case.name == "ssum" then
            source = case.text
            break
        end
    end
    local f = reader.read(assert(source, "missing scalar sum fixture"))[1]
    local target = {
        integerRegisters = {8, 7, 9, 10, 4, 6},
        floatRegisters = {},
        preservedInternal = {[4] = true, [6] = true},
        preservedC = {[4] = true, [6] = true},
        scratchInt = 12,
        scratchFloat = 80,
        integerArguments = {8, 7, 3, 2, 9, 10},
    }
    test(checker.run(f, target, allocate.run(f, target)))
end

return M
