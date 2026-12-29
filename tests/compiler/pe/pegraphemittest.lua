-- The graph stage's route to machine code (nupp.compiler.pe.graphstage):
-- `emit` lowers a handler-ABI graph through the owned backend straight to
-- ARM64 words, and `place` binds the calls of that code where it is put.
-- The graph here is built by hand, so nothing is derived or run. The x86-64
-- encoder, selector, calling conventions and relocations are held to fixed bytes.
local test = require("assert")
local graph = require("nupp.compiler.vm.graph")
local graphstage = require("nupp.compiler.pe.graphstage")
local arm = require("nupp.compiler.backend.arm64.encode")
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
    local x64 = require("nupp.compiler.backend.x64.code")
    local encoding = require("nupp.compiler.backend.x64.encode")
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
    local words = graphstage.place(sys, address, {[CHARGE] = callee})
    local bytes = {}
    for at, word in ipairs(words) do
        bytes[at] = string.char(word & 255, word >> 8 & 255, word >> 16 & 255, word >> 24)
    end
    local bound = table.concat(bytes)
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
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
    local x64 = require("nupp.compiler.backend.x64.encode")
    local f = reader.read(
        [[
function %forward(i64, i64) -> i64 tail {
    sig0 = (i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail
    sig1 = (i64) -> i64 system_v
    fn0 = %target sig0
    fn1 = %outside sig1
block0(v0:i64, v1:i64):
    v2 = call fn1(v0)
    v3 = call fn1(v2)
    v4 = call fn1(v3)
    v5 = call fn1(v4)
    v6 = iadd.i64 v4, v5
    return_call fn0(v0, v1, v2, v3, v4, v5, v6, v6)
}
function %target(i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail {
block0(v0:i64, v1:i64, v2:i64, v3:i64, v4:i64, v5:i64, v6:i64, v7:i64):
    return v7
}
]]
    )[1]
    for _, systemV in ipairs({true, false}) do
        local emitted = selector.run(f, systemV)
        local reused = false
        for offset = 16, 24, 8 do
            local restore = x64.memory(64, "\x8b", 3, 15, offset)
            local overwrite = x64.memory(64, "\x89", 10, 15, offset)
            local read = emitted.bytes:find(restore, 1, true)
            if read then
                local write = assert(emitted.bytes:find(overwrite, 1, true), "reuse the word for an outgoing argument")
                test(read < write, "the outgoing argument cannot overwrite the saved register")
                reused = true
            end
        end
        test(reused, "restore RBX from a word the outgoing arguments take")
    end
end

function M.x64FloatScratchKeepsOutgoingArgumentsLive()
    local target = require("nupp.compiler.backend.x64.target")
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

function M.anX64AtomicLoadAndCompareAndSwapNeedNoRuntimeSymbol()
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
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
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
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
    test(emitted:find("\x0f\xb6", 1, true), "zero-extend the low byte of the loaded word")
    test(not emitted:find("\x0f\x7e", 1, true), "the integer bitcast stays in the integer bank")
end

function M.anX64BranchKeepsComparisonResultsOnlyWhenTheyAreUsed()
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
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
    local paths = require("tests.helpers.paths")
    local reader = require("nupp.compiler.backend.reader")
    local checker = require("nupp.compiler.backend.allocationcheck")
    local selector = require("nupp.compiler.backend.x64.select")
    local target = require("nupp.compiler.backend.x64.target")
    local cases = dofile(paths.tests .. "/core/s0/cases.nupp")({arm = arm})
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
    local paths = require("tests.helpers.paths")
    local reader = require("nupp.compiler.backend.reader")
    local allocate = require("nupp.compiler.backend.allocate")
    local checker = require("nupp.compiler.backend.allocationcheck")
    local cases = dofile(paths.tests .. "/core/s0/cases.nupp")({arm = arm})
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

function M.test_x64_encoding()
    local x64 = require("nupp.compiler.backend.x64.encode")
    test.eq(x64.registers(64, "\x89", 10, 13), "\x4d\x89\xd5", "mov r13, r10")
    test.eq(x64.registers(8, "\x88", 4, 0), "\x40\x88\xe0", "mov al, spl")
    test.eq(x64.registers(16, "\x89", 9, 8), "\x66\x45\x89\xc8", "mov r8w, r9w")
    test.eq(x64.memory(64, "\x8b", 0, 4, 0), "\x48\x8b\x04\x24", "mov rax, [rsp]")
    test.eq(x64.memory(64, "\x8b", 9, 12, 0), "\x4d\x8b\x0c\x24", "mov r9, [r12]")
    test.eq(x64.memory(64, "\x8b", 0, 5, 0), "\x48\x8b\x45\x00", "mov rax, [rbp]")
    test.eq(x64.memory(64, "\x8b", 10, 13, -8), "\x4d\x8b\x55\xf8", "mov r10, [r13 - 8]")
    test.eq(x64.memory(64, "\x8b", 10, 13, 128), "\x4d\x8b\x95\x80\x00\x00\x00", "mov r10, [r13 + 128]")
    test.eq(x64.indexed(64, "\x8b", 9, 10, 12, 3, 127), "\x4f\x8b\x4c\xe2\x7f", "mov r9, [r10 + r12*8 + 127]")
    test.eq(x64.registers(32, "\x0f\x58", 9, 10, "\xf2"), "\xf2\x45\x0f\x58\xca", "addsd xmm9, xmm10")
    test.eq(x64.moveImmediate(9, 0x1122334455667788), "\x49\xb9\x88\x77\x66\x55\x44\x33\x22\x11", "movabs r9")
    test.eq(x64.integerImmediate(9, 0, 256), "\x49\x81\xc1\x00\x01\x00\x00", "add r9, 256")
    test.eq(x64.integerImmediate(9, 5, -128), "\x49\x83\xe9\x80", "sub r9, -128")
    test.eq(x64.integerImmediate(9, 7, 0), "\x49\x83\xf9\x00", "cmp r9, 0")
    test.eq(x64.relative32("\xe8", -4), "\xe8\xfc\xff\xff\xff", "call rel32")
    test.eq((pcall(x64.indexed, 64, "\x8b", 9, 10, 4, 0, 0)), false, "RSP is invalid as a SIB index")
    test.eq((pcall(x64.relative32, "\xe8", 0x80000000)), false, "rel32 displacement overflow")
end

function M.test_x64_sse2_encoding_and_packet_preservation()
    local x64 = require("nupp.compiler.backend.x64.encode")
    local entry = require("nupp.compiler.backend.x64.entry")
    local target = require("nupp.compiler.backend.x64.target")

    test.eq(x64.loadVector(9, 12, 0), "\xf3\x45\x0f\x6f\x0c\x24", "movdqu xmm9, [r12]")
    test.eq(x64.loadVector(9, 10, 127, 12), "\xf3\x47\x0f\x6f\x4c\x22\x7f", "movdqu with an extended index")
    test.eq(x64.storeVector(9, 12, 0), "\xf3\x45\x0f\x7f\x0c\x24", "movdqu [r12], xmm9")
    test.eq(x64.storeVector(9, 12, 127, 10), "\xf3\x47\x0f\x7f\x4c\x14\x7f", "movdqu to an extended index")
    test.eq(x64.combineVector("\xfb", 1, 12), "\x66\x41\x0f\xfb\xcc", "psubq xmm1, xmm12")
    test.eq(x64.combineVector("\x59", 8, 2), "\x66\x44\x0f\x59\xc2", "mulpd xmm8, xmm2")
    test.eq(x64.copyVector(9, 10), "\x45\x0f\x28\xca", "movaps xmm9, xmm10")
    test.eq(x64.joinLanes(9, 10), "\x66\x45\x0f\x14\xca", "unpcklpd xmm9, xmm10")
    test.eq(x64.zeroVector(9), "\x66\x45\x0f\xef\xc9", "pxor xmm9, xmm9")
    test.eq(x64.addI64x2(9, 10), "\x66\x45\x0f\xd4\xca", "paddq xmm9, xmm10")
    test.eq(
        x64.sumI64x2(11, 9, 15),
        "\x66\x45\x0f\x70\xf9\x4e\x66\x45\x0f\xd4\xf9\x66\x4d\x0f\x7e\xfb",
        "shuffle, add and move to r11"
    )

    local saveLast = "\xf3\x44\x0f\x7f\xbc\x24\x90\0\0\0"
    local loadLast = "\xf3\x44\x0f\x6f\xbc\x24\x90\0\0\0"
    test.eq(x64.storeVector(15, 4, 144), saveLast, "save all of xmm15")
    test.eq(x64.loadVector(15, 4, 144), loadLast, "restore all of xmm15")
    local windows, sysv = entry.packet(false, 0), entry.packet(true, 0)
    for register = 6, 15 do
        local offset = (register - 6) * 16
        local saved = x64.storeVector(register, target.RSP, offset)
        local restored = x64.loadVector(register, target.RSP, offset)
        local saveAt = assert(windows:find(saved, 1, true))
        test(assert(windows:find(restored, 1, true)) > saveAt)
        test(sysv:find(saved, 1, true) == nil and sysv:find(restored, 1, true) == nil)
    end
end

function M.test_x64_selects_vector_loop_operands()
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
    local x64 = require("nupp.compiler.backend.x64.encode")
    local f = reader.read(
        [[
function %vector(i64, i64) -> i64 tail {
block0(v0:i64, v1:i64):
    v2 = vsplat.i64x2 0
    v3 = vload.i64x2 v0, v1
    v4 = vbin.i64x2 add v2, v3
    jump block1(v4)
block1(v5:v128):
    v6 = vload.i64x2 v0+16
    v7 = vbin.i64x2 add v5, v6
    v8 = vreduce.i64x2 add v7
    v9 = iconst.i64 0x1122334455667788
    v10 = iconst.i64 0x12345678
    v11 = iadd.i64 v8, v10
    return v11
}
]]
    )[1]
    for _, sysv in ipairs({false, true}) do
        local emitted = selector.run(f, sysv)
        test.eq(#emitted.calls, 0)
        test(emitted.bytes:find("\x0f\xef", 1, true) ~= nil, "zero")
        test(emitted.bytes:find("\x0f\x6f", 1, true) ~= nil, "vector load")
        test(emitted.bytes:find("\x0f\xd4", 1, true) ~= nil, "packed wrapping add")
        test(emitted.bytes:find("\x0f\x70", 1, true) ~= nil, "horizontal sum")
        test(emitted.bytes:find("\x88\x77\x66\x55\x44\x33\x22\x11", 1, true) == nil, "unused literal")
        local immediate = false
        for register = 0, 15 do
            test(emitted.bytes:find(x64.moveImmediate(register, 0x12345678), 1, true) == nil, "folded literal")
            immediate = immediate or emitted.bytes:find(x64.integerImmediate(register, 0, 0x12345678), 1, true) ~= nil
        end
        test(immediate, "the scalar add uses its immediate operand")
    end
end

function M.test_x64_zero_comparison_uses_arithmetic_flags()
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
    local x64 = require("nupp.compiler.backend.x64.encode")
    local source = [[
function %%count(i64) -> i64 tail {
block0(v0:i64):
    v2 = iconst.i64 1
    v3 = isub v0, v2
    v1 = iconst.i64 0
    v4 = icmp %s v3, v1
    brif v4, block1(), block2()
block1:
    return v3
block2:
    return v0
}
]]
    for _, predicate in ipairs({"eq", "ne", "slt"}) do
        local f = reader.read(source:format(predicate))[1]
        local emitted = selector.run(f, true)
        local hasCompare = false
        for reg = 0, 15 do
            hasCompare = hasCompare or emitted.bytes:find(x64.registers(64, "\x85", reg, reg), 1, true) ~= nil
        end
        test.eq(hasCompare, predicate == "slt", "signed comparison needs more than ZF")
    end
end

function M.test_x64_scalar_abi()
    local abi = require("nupp.compiler.backend.x64.abi")
    local ir = require("nupp.compiler.backend.ir")
    local kinds = {
        ir.I64,
        ir.F64,
        ir.I64,
        ir.F32,
        ir.I64,
        ir.I64,
        ir.I64,
        ir.I64,
        ir.I64,
        ir.F64,
        ir.F64,
        ir.F64,
        ir.F64,
        ir.F64,
        ir.F64,
        ir.F64,
    }
    local win = abi.arguments(kinds, false)
    test.eq(abi.homeBytes(false), 32)
    test.eq(abi.name(win.registers[1]), "rcx")
    test.eq(abi.name(win.registers[2]), "xmm1")
    test.eq(abi.name(win.registers[3]), "r8")
    test.eq(abi.name(win.registers[4]), "xmm3")
    test.eq(abi.name(abi.win64IntegerArgument(2)), "rdx")
    test.eq(win.offsets[5], 0)
    test.eq(win.offsets[16], 88)
    test.eq(win.stackBytes, 96)

    local sys = abi.arguments(kinds, true)
    test.eq(abi.homeBytes(true), 0)
    test.eq(abi.name(sys.registers[1]), "rdi")
    test.eq(abi.name(sys.registers[2]), "xmm0")
    test.eq(abi.name(sys.registers[3]), "rsi")
    test.eq(abi.name(sys.registers[4]), "xmm1")
    test.eq(abi.name(sys.registers[8]), "r9")
    test.eq(abi.name(sys.registers[15]), "xmm7")
    test.eq(sys.offsets[9], 0)
    test.eq(sys.offsets[16], 8)
    test.eq(sys.stackBytes, 16)
    test.eq(sys.floatRegisters, 8)
end

function M.test_x64_relocation()
    local code = require("nupp.compiler.backend.x64.code")
    local builder = code.new()
    code.label(builder, 1)
    code.branch(builder, "\x0f\x85", 2)
    code.link(builder, "\xe8", "callee")
    code.link(builder, "\xe9", "alias")
    code.label(builder, 2)
    code.branch(builder, "\xe9", 1)
    local emitted = code.finish(builder)
    local prefix = "\x0f\x85\x0a\0\0\0"
    local suffix = "\xe9\xeb\xff\xff\xff"
    test.eq(emitted.bytes, prefix .. "\xe8\0\0\0\0\xe9\0\0\0\0" .. suffix)
    test.eq(code.extent(emitted), #emitted.bytes + 2 * 13)
    test.eq(
        code.place(emitted, 0x1000, {
            callee = 0x1020,
            alias = 0x1000
        }),
        prefix .. "\xe8\x15\0\0\0\xe9\xf0\xff\xff\xff" .. suffix,
        "call forward and jump backward"
    )
    local far = 0x554433221100
    test.eq(
        code.place(emitted, 0x1000, {
            callee = far,
            alias = far
        }),
        prefix .. "\xe8\x0a\0\0\0\xe9\x05\0\0\0" .. suffix .. "\x49\xbb\x00\x11\x22\x33\x44\x55\0\0\x41\xff\xe3",
        "a far call and a tail jump share one veneer by address"
    )
    test.eq((pcall(code.place, emitted, 0x1000, {callee = far})), false, "unbound alias")
end

function M.test_x64_arena_return()
    local reader = require("nupp.compiler.backend.reader")
    local selector = require("nupp.compiler.backend.x64.select")
    local f = reader.read(
        [[
function %sum(i64, i64) -> i64 tail {
block0(v0:i64, v1:i64):
    v2 = iadd.i64 v0, v1
    return v2
}
]]
    )[1]
    local sys, win = selector.run(f, true), selector.run(f, false)
    test.eq(sys.frameBytes, 16)
    test.eq(sys.bytes, win.bytes, "internal convention is the same on both targets")
    test.eq(#sys.calls, 0)
    test.eq(sys.bytes:sub(-3), "\x41\xff\x27", "jump to the return address in the arena")
end

return M
