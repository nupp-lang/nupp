-- The graph stage prototype (nupp.compiler.pe.graphstage): a run of bytecode
-- compiled into one handler-ABI native graph by specializing the derived
-- handler graphs on its instructions, lowered through the owned backend and
-- run on the bridge. Generated programs must leave what the shipped
-- interpreter's handlers leave.
--
-- `NUPP_PE_MEASURE=1 ./bin/nupp test pegraphstagetest` also measures four
-- loops of moves and branches, two of integer arithmetic and one that sums
-- an array. ARM64 reports eight variants. Linux and Windows x86-64 pair the
-- owned backend with Clang. The report is build/pe-graphstage-measure.md.
-- `NUPP_PE_SURVEY=1` writes what the arithmetic handlers hold to
-- build/pe-graphstage-survey.txt.
local test = require("assert")
local paths = require("tests.helpers.paths")
local scratchdir = require("tests.helpers.scratchdir")
local graphstage = require("nupp.compiler.pe.graphstage")
local handlers = require("nupp.compiler.pe.handlers")
local harness = dofile(paths.tests .. "/compiler/pe/codeharness.lua")
local cases = dofile(paths.tests .. "/compiler/pe/differentialcases.lua")
local GRAPH_STAGE = cases.GRAPH_STAGE
local M = {}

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

local FIELDS, HALT = harness.FIELDS, harness.HALT
local opcode, encode = harness.opcode, harness.encode
local FULL = os.getenv("NUPP_PE_MEASURE") == "1"
local ITERATIONS = FULL and 10000000 or 1000
-- A shared machine slows some runs: the least of several is what the code
-- costs.
local TEMPLATES = 128
local ROUNDS = tonumber(os.getenv("NUPP_PE_ROUNDS")) or FULL and 5 or 1
local COMPILES = FULL and 20 or 1
local REPORT = paths.root .. "/build/pe-graphstage-measure.md"
local INT = 0x7fff000000000000
local TRUE, FALSE, CELL = 0x7ffb000000000000, 0x7ffa000000000000, 0xfffc000000004000
local PAYLOAD = 0x0000ffffffffffff
-- An opcode of this suite's own, which no handler is derived for: `WSum a c`
-- leaves in slot `a` the wrapping sum, as an immediate integer, of the first
-- words of the harness's array, as many as the integer in slot `c`. Its
-- handler graph is the loop a native function summing an array compiles to.
local WSUM = 250
local WSUM_ARM64_WORD_LIMIT = 256

local function scratch()
    return scratchdir.make()
end

-- The whole of `program` as one graph, or nil when its first instruction
-- has no handler graph.

--- Every pass is held to leaving a closed graph, but where `timed`. The
--- second result is the pass manager's report.
local function composed(s, program, options, timed, entry)
    entry = entry or program.entry or 0
    if not s.graphs[program.code:byte(entry * 16 + 1)] then
        return nil
    end
    -- Compiled code counts no back edges: its function is compiled already.
    local with = {
        check = not timed,
        entry = entry,
        exitAt = program.exitAt,
        effects = s.effects,
        context = {[TEMPLATES] = 0},
        machine = harness.target(s, "whole").machine,
    }
    for k, v in pairs(options or {}) do
        with[k] = v
    end
    for name in (os.getenv("NUPP_PE_WITHOUT") or ""):gmatch("%a+") do
        with.disabled = with.disabled or {}
        with.disabled[name] = true
    end
    -- The measurements again with the integer tests taken to pass.
    if with.speculate and os.getenv("NUPP_PE_INTEGERS") then
        with.integers = true
    end
    local last = program.last or #program.code // 16 - 1
    local g, report = graphstage.compose(s.graphs, program.code, 0, last, with)

    return g, report
end

local function emit(s, g, phases)
    local code = graphstage.emit(g, harness.target(s, "whole"), phases)
    for _, call in ipairs(code.calls) do
        test((s.callees or harness.CALLEES)[call.name], "a call of " .. call.name .. ", which nothing binds")
    end

    return code
end

-- Code entered at the program's entry instruction. Where the instruction
-- has no handler graph, the interpreter runs the program.
local function compiled(s, program, options, phases, entry)
    local started = os.clock()
    local g, report = composed(s, program, options, phases ~= nil, entry)
    if not g then
        return nil
    end
    if phases then
        phases.compose = (phases.compose or 0) + os.clock() - started
    end
    local code = emit(s, g, phases)
    code.graph, code.report = g, report

    return code
end

local function agree(s, programs, options, label)
    local dir = scratch()
    local expected = harness.runInterpreted(s, programs, dir)
    local actual = harness.runCompiled(s, programs, dir, function(program, entry)
        return compiled(s, program, options, nil, entry)
    end)
    for p in ipairs(programs) do
        test(#actual[p] == #expected[p], label .. ": program " .. p .. " runs")
        for slice, row in ipairs(actual[p]) do
            for i, field in ipairs(FIELDS) do
                test.eq(row[i], expected[p][slice][i], ("%s: program %d slice %d %s"):format(label, p, slice, field))
            end
        end
    end

    return actual
end

-- Each option set of the shared cases (differentialcases.lua), which the
-- differential also runs. A cheaper pipeline, a spent budget and a pass left
-- out change how good the code is, never what it does; and a function is
-- entered at more than its first instruction.
function M.test_generated_programs_agree_with_the_interpreter()
    if not harness.supported() then
        return
    end
    local s = harness.built()
    local generated = harness.generate(GRAPH_STAGE.seed, FULL and GRAPH_STAGE.fullCount or GRAPH_STAGE.count)
    for _, set in ipairs(GRAPH_STAGE.sets) do
        agree(s, cases.programsOf(set, generated), set.options, set.label)
    end
    agree(s, generated, {disabled = {vectorize = true}}, "generated programs with vectorization disabled")
    local exits = {}
    for _, p in ipairs(generated) do
        for at = 0, #p.code // graphstage.INSTRUCTION_BYTES - 1 do
            local copy = {}
            for field, value in pairs(p) do
                copy[field] = value
            end
            copy.exitAt = at
            exits[#exits + 1] = copy
        end
    end
    agree(s, exits, nil, "generated programs with forced exits")
end

-- No compiled code at all: every instruction runs its derived handler as the
-- owned backend lowered it, dispatched through the table. Compiled code
-- leaves to these handlers, so they are checked by themselves too.
function M.test_the_emitted_interpreter_agrees_with_the_shipped_handlers()
    if not harness.supported() then
        return
    end
    local s = harness.built()
    local programs = harness.generate(7, 120)
    local dir = scratch()
    local expected = harness.runInterpreted(s, programs, dir)
    local actual = harness.runCompiled(s, programs, dir)
    test.eq(#expected, #programs)
    for p in ipairs(programs) do
        test.eq(#actual[p], 1, "program " .. p .. " runs once")
        test.eq(#expected[p], 1, "program " .. p .. " is interpreted once")
        for i, field in ipairs(FIELDS) do
            test.eq(actual[p][1][i], expected[p][1][i], ("program %d %s"):format(p, field))
        end
    end
end

local function workloads()
    local move, notOp, nilOp = opcode("Move"), opcode("Not"), opcode("Nil")
    local jmpIf, jmpIfNot, getCell = opcode("JmpIf"), opcode("JmpIfNot"), opcode("GetCell")
    return {
        {name = "toggle", body = {{op = notOp, a = 1, b = 1}, {op = move, a = 2, b = 1}, {op = jmpIf, a = 0, d = -3}}},
        {
            name = "moves",
            body = {
                {op = move, a = 2, b = 1},
                {op = move, a = 3, b = 2},
                {op = move, a = 4, b = 3},
                {op = move, a = 6, b = 4},
                {op = move, a = 7, b = 6},
                {op = notOp, a = 1, b = 1},
                {op = nilOp, a = 3},
                {op = jmpIf, a = 0, d = -8}
            }
        },
        {
            name = "branchy",
            body = {
                {op = notOp, a = 1, b = 1},
                {op = jmpIfNot, a = 1, d = 1},
                {op = move, a = 2, b = 1},
                {op = nilOp, a = 4},
                {op = jmpIf, a = 0, d = -5}
            }
        },
        {
            name = "sum",
            regs = {TRUE, INT, INT | 1, FALSE, INT | (1 << 40), INT, 0, 0},
            body = {
                {op = opcode("Add"), a = 1, b = 1, c = 2},
                {op = opcode("Lt"), a = 3, b = 1, c = 4},
                {op = jmpIf, a = 3, d = -3}
            }
        },
        {
            name = "sums",
            regs = {TRUE, INT, INT | 1, FALSE, INT | (1 << 40), INT, INT | 3, 0},
            body = {
                {op = opcode("Add"), a = 1, b = 1, c = 2},
                {op = opcode("Add"), a = 5, b = 5, c = 2},
                {op = opcode("Add"), a = 6, b = 6, c = 5},
                {op = opcode("Lt"), a = 3, b = 1, c = 4},
                {op = jmpIf, a = 3, d = -5}
            }
        },
        {
            name = "cells",
            body = {
                {op = getCell, a = 3, b = 5},
                {op = move, a = 4, b = 3},
                {op = notOp, a = 1, b = 1},
                {op = jmpIf, a = 0, d = -4}
            }
        },
        {
            -- Each iteration sums the harness's whole array: its time is per
            -- word summed.
            name = "wsum",
            regs = {TRUE, INT, INT | harness.DATA_WORDS, 0, 0, 0, 0, 0},
            iterations = math.max(3, ITERATIONS * 16 // harness.DATA_WORDS),
            elements = harness.DATA_WORDS,
            body = {{op = WSUM, a = 1, c = 2}, {op = jmpIf, a = 0, d = -2}}
        }
    }
end

local function program(w)
    local instructions = {}
    for i, ins in ipairs(w.body) do
        instructions[i] = ins
    end
    instructions[#instructions + 1] = {op = HALT}

    return {
        code = encode(instructions),
        remaining = w.iterations or ITERATIONS,
        cancelled = 0,
        status = 0,
        regs = w.regs or {TRUE, FALSE, 0, 0, 0, CELL, 0, 0}
    }
end

function M.aFunctionCanExitAtEveryInstructionBoundary()
    if not harness.supported() then
        return
    end
    local instructions = {
        {op = opcode("Not"), a = 1, b = 1},
        {op = opcode("JmpIfNot"), a = 1, d = 1},
        {op = opcode("Move"), a = 2, b = 1},
        {op = opcode("Nil"), a = 3},
        {op = opcode("Move"), a = 4, b = 2},
    }
    local reference, stopped, resumed = {}, {}, {}
    for cut = 0, #instructions do
        local index = cut + 1
        reference[index] = program({body = {table.unpack(instructions, 1, cut)}})
        stopped[index] = program({body = instructions})
        stopped[index].exitAt = cut
        stopped[index].stopOpcode = instructions[index] and instructions[index].op or HALT
        resumed[index] = program({body = instructions})
        resumed[index].exitAt = cut
    end
    local s = harness.built()
    local dir = scratch()
    local expected = harness.runInterpreted(s, reference, dir)
    local actual = harness.runCompiled(s, stopped, dir, function(prog)
        return compiled(s, prog)
    end)
    for index, run in ipairs(actual) do
        test.eq(run[1][6], index, "dispatch resumes at the forced instruction")
        for at, field in ipairs(FIELDS) do
            test.eq(run[1][at], expected[index][1][at], field .. " at instruction " .. index)
        end
    end
    -- Give the interpreter the original suffix to check that it can resume there.
    agree(s, resumed, nil, "resume after the forced exit")
end

local function show(g)
    local out = {}

    local function arg(a)
        if type(a) == "table" then
            local parts = {}
            for k, v in pairs(a) do
                parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
            end
            table.sort(parts)
            return "{" .. table.concat(parts, ",") .. "}"
        end

        return tostring(a)
    end

    local function list(values)
        local parts = {}
        for i, v in ipairs(values or {}) do
            parts[i] = arg(v)
        end

        return table.concat(parts, " ")
    end

    for _, b in ipairs(g.blocks) do
        out[#out + 1] = ("block %d (%s)"):format(b.id, list(b.params))
        for at, op in ipairs(b.op) do
            out[
                #out + 1
            ] = ("  %s:%s = %s %s"):format(tostring(b.dst[at]), tostring(g.exactTypes[b.dst[at]]), op, list(b.args[at]))
        end
        local t = b.term
        local line = "  " .. t.kind .. " " .. tostring(t.value or "") .. " " .. list(t.args)
        for _, e in ipairs(t.edges or {}) do
            line = line .. " -> " .. e.target .. "(" .. list(e.args) .. ")"
        end
        out[#out + 1] = line
    end

    return table.concat(out, "\n")
end

-- The leaf graph of the runtime function a call's declaration names, for
-- the modules whose functions the graph stage inlines.
local INLINED = {
    ["nupp.runtime.core.guestarith"] = true,
    ["nupp.runtime.core.coreintegers"] = true,
    ["nupp.runtime.core.guestops"] = false,
    -- The check that a value is a cell: the harness's cell is a real one.
    ["nupp.runtime.core.guestops.cellHeader"] = true
}
local ARITHMETIC = {"Add", "Lt"}
-- Derived by the harness with its calls left in; inlined here.
local REDERIVED = {"GetCell"}

local function resolver(s)
    local units = require("nupp.compiler.pe.units")
    local service = require("nupp.compiler.vm.nativeservice")
    local made = {}
    return function(declaration)
        local key = tostring(declaration.moduleName) .. "." .. tostring(declaration.name)
        if made[key] == nil then
            made[key] = false
            if INLINED[declaration.moduleName] or INLINED[key] then
                local module = s.build.session.module(declaration.moduleName)
                local owner = module.exports[declaration.name] or module.functions[declaration.name]
                local ok, g = pcall(function()
                    return units.graph(
                        owner,
                        service.options(s.build.catalog, owner),
                        require("nupp.compiler.vm.nativegraph")
                    )
                end)
                made[key] = ok and g or false
                if not ok then
                    io.stderr:write("no graph of " .. key .. ": " .. tostring(g) .. "\n")
                end
            end
        end

        return made[key] or nil
    end
end

-- What each runtime function the handler graphs call can do to memory, by
-- its qualified name, from its own leaf graph (`graphstage.summarize`).
local function effects(s)
    local units = require("nupp.compiler.pe.units")
    local service = require("nupp.compiler.vm.nativeservice")
    local out = {}
    for _, g in pairs(s.graphs) do
        for _, b in ipairs(g.blocks) do
            for at, op in ipairs(b.op) do
                local d = op == "NativeLeafCall" and b.args[at][1]
                local key = d and tostring(d.moduleName) .. "." .. tostring(d.name)
                if key and out[key] == nil then
                    out[key] = false
                    local ok, callee = pcall(function()
                        local module = s.build.session.module(d.moduleName)
                        local owner = module.exports[d.name] or module.functions[d.name]
                        return units.graph(
                            owner,
                            service.options(s.build.catalog, owner),
                            require("nupp.compiler.vm.nativegraph")
                        )
                    end)
                    if ok then
                        out[key] = graphstage.summarize(callee) or false
                    end
                end
            end
        end
    end

    return out
end

local function summary(g)
    local m = graphstage.measure(g)
    local calls, ops = {}, {}
    for _, b in ipairs(g.blocks) do
        for at, op in ipairs(b.op) do
            ops[op] = (ops[op] or 0) + 1
            if op == "NativeLeafCall" or op == "NativeHelperCall" then
                local d = b.args[at][1]
                local callee = tostring(d.moduleName) .. "." .. tostring(d.name)
                calls[callee] = (calls[callee] or 0) + 1
            end
        end
    end
    local names, kinds = {}, {}
    for k, v in pairs(calls) do
        names[#names + 1] = k .. " x" .. v
    end
    for k, v in pairs(ops) do
        kinds[#kinds + 1] = k .. " x" .. v
    end
    table.sort(names)
    table.sort(kinds)

    return (
        "%d blocks, %d instructions, %d slot reads, %d slot writes, %d exits\n  calls: %s\n  ops: %s"
    ):format(
        m.blocks,
        m.instructions,
        m.slotReads,
        m.slotWrites,
        m.exits,
        table.concat(names, ", "),
        table.concat(kinds, ", ")
    )
end

-- The handler graph of `WSum`, in the shape of derived handler `model`: the
-- count and the array's address read, a loop that tests its index against
-- the count and adds the word there, and the sum written as an integer.
local function wsumHandler(model)
    local graph = require("nupp.compiler.vm.graph")
    local g = graph.newNative(model.native.params, model.native.result, model.native.abi)
    g.source = model.source

    local function emit(b, op, args, kind)
        return graph.emitNative(g, b, op, args, kind)
    end

    local function literal(b, value, kind)
        return emit(b, "NativeConstant", {tostring(value)}, kind or "int64")
    end

    local function block(kinds)
        local b = graph.block(g)
        for i, kind in ipairs(kinds) do
            b.params[i] = graph.nativeValue(g, kind)
        end

        return b
    end

    local OPERAND = {kind = "uint8", lifetime = "body", result = "int64", source = "code", width = 1}
    local entry = block({})
    local head = block({"int64", "int64", "int64", "voidptr", "int64"})
    local body = block({"int64", "int64", "int64", "voidptr", "int64"})
    local done = block({"int64", "int64"})
    -- The operands, the count and the array.
    local a = emit(entry, "ProgramLoad", {1, literal(entry, 1), OPERAND}, "int64")
    local c = emit(entry, "ProgramLoad", {1, literal(entry, 3), OPERAND}, "int64")
    local counted = emit(
        entry,
        "FrameSlotRead",
        {6, 2, c, {class = "v", kind = "uint64", width = 8, write = false}},
        "uint64"
    )
    local count = emit(
        entry,
        "NativeWordCast",
        {emit(entry, "IAnd", {counted, literal(entry, PAYLOAD, "uint64")}, "uint64")},
        "int64"
    )
    local array = emit(
        entry,
        "NativeLoad",
        {
            5,
            literal(entry, harness.DATA_POINTER),
            {kind = "voidptr", signed = false, source = "live", width = 8, write = false}
        },
        "voidptr"
    )
    entry.term = {
        kind = "jump",
        edges = {{target = head.id, args = {literal(entry, 0), literal(entry, 0), count, array, a}}},
        pos = 0
    }
    -- While the index is below the count.
    local p = head.params
    head.term = {
        kind = "branch",
        value = emit(head, "NativeICmp", {p[1], p[3], "<"}, "boolean"),
        edges = {{target = body.id, args = {p[1], p[2], p[3], p[4], p[5]}}, {target = done.id, args = {p[2], p[5]}}},
        pos = 0
    }
    p = body.params
    local word = emit(
        body,
        "NativeLoad",
        {
            p[4],
            emit(body, "IShl", {p[1], literal(body, 3)}, "int64"),
            {kind = "int64", signed = true, source = "live", width = 8, write = false}
        },
        "int64"
    )
    local sum = emit(body, "IAdd", {p[2], word}, "int64")
    local next = emit(body, "IAdd", {p[1], literal(body, 1)}, "int64")
    body.term = {kind = "jump", edges = {{target = head.id, args = {next, sum, p[3], p[4], p[5]}}}, pos = 0}
    -- The sum, as an immediate integer, and on to the next instruction.
    p = done.params
    local low = emit(
        done,
        "IAnd",
        {emit(done, "NativeWordCast", {p[1]}, "uint64"), literal(done, PAYLOAD, "uint64")},
        "uint64"
    )
    local tagged = emit(done, "IOr", {low, literal(done, ("0x%x"):format(INT), "uint64")}, "uint64")
    emit(done, "FrameSlotWrite", {6, 2, p[2], tagged, {class = "v", kind = "uint64", width = 8, write = true}})
    local address = emit(done, "NativeAddress", {1}, "uint64")
    local following = emit(
        done,
        "NativePointer",
        {emit(done, "IAdd", {address, literal(done, 16, "uint64")}, "uint64")},
        "voidptr"
    )
    done.term = {kind = "dispatch", args = {following, 2, 3, 4, 5, 6}, edges = {}, pos = 0}

    return g
end

-- Add a handler to both sides, with its small helpers inlined. The harness
-- gives the remaining helpers no effects. These inputs use immediate values
-- and stay on the paths that handle them directly.
local function addHandler(s, name)
    local code = opcode(name)
    local g = graphstage.inline(handlers.derive(s.step, code, s.build).graph, s.resolve)
    s.graphs[code] = g
    for _, block in ipairs(g.blocks) do
        for at, op in ipairs(block.op) do
            if op == "NativeLeafCall" or op == "NativeHelperCall" then
                local declaration = block.args[at][1]
                local callee = declaration.moduleName .. "." .. declaration.name
                if not harness.CALLEES[callee] then
                    harness.EXTRA.callees[callee] = true
                end
                s.callees[callee] = true
            end
        end
    end
    harness.EXTRA.opcodes[#harness.EXTRA.opcodes + 1] = {name = name, code = code}
end

local function extended()
    local s = harness.built()
    if s.resolve then
        return s
    end
    s.resolve = resolver(s)
    s.callees = {}
    for name in pairs(harness.CALLEES) do
        s.callees[name] = true
    end
    for _, name in ipairs(ARITHMETIC) do
        addHandler(s, name)
    end
    for _, name in ipairs(REDERIVED) do
        local code = opcode(name)
        s.graphs[code] = graphstage.inline(handlers.derive(s.step, code, s.build).graph, s.resolve)
    end
    assert(s.graphs[WSUM] == nil, "WSum's opcode is taken")
    s.graphs[WSUM] = wsumHandler(s.graphs[opcode("Move")])
    harness.EXTRA.opcodes[#harness.EXTRA.opcodes + 1] = {name = "WSum", code = WSUM}
    s.effects = effects(s)

    return s
end

-- base-passes: Checks the existing charge and resumption ABI across slices.
function M.graphResumesAcrossBudgetCharges()
    if not harness.supported() then
        return
    end
    local s = extended()
    local loop = program({
        body = {
            {op = opcode("Add"), a = 1, b = 1, c = 2},
            {op = opcode("Lt"), a = 3, b = 1, c = 4},
            {op = opcode("JmpIf"), a = 3, d = -3},
        },
        regs = {TRUE, INT, INT | 1, FALSE, INT | 5, 0, 0, 0},
        iterations = 0
    })
    loop.slice = 1
    local rows = agree(s, {loop}, nil, "budget charges")[1]
    test.eq(#rows, 5)
    for slice = 1, 4 do
        test.eq(rows[slice][17], 3, "resumes at the back edge")
        test.eq(rows[slice][10], INT | slice, "counter at the safepoint")
    end
    test.eq(rows[5][10], INT | 5, "counter after the loop")
end

-- These scalar corpus functions work in the harness's eight-slot window
-- with immediate operands and return through a single result slot.
local SCALAR_BRANCHES = {
    clamp = {{{-5, 0, 100}, 0}, {{50, 0, 100}, 50}, {{250, 0, 100}, 100}, {{3, 3, 3}, 3}},
    maxOf = {{{3, 8}, 8}, {{8, 3}, 8}, {{-1, -1}, -1}},
    inRange = {{{5, 1, 9}, true}, {{0, 1, 9}, false}, {{10, 1, 9}, false}},
    exclusive = {{{true, true}, false}, {{true, false}, true}, {{false, true}, true}, {{false, false}, false}},
    gcd = {{{12, 18}, 6}, {{7, 13}, 1}, {{100, 4}, 4}, {{21, 14}, 7}}
}

local function immediate(value)
    if type(value) == "boolean" then
        return value and TRUE or FALSE
    end

    return INT | (value & PAYLOAD)
end

-- base-passes: Exercises scalar branches through the existing graph emitter.
function M.scalarBranchesResumeAtEveryInstructionBoundary()
    if not harness.supported() then
        return
    end
    local chunk = require("nupp.compiler.vm.corechunk")
    local programgraph = require("nupp.compiler.vm.programgraph")
    local route = require("nupp.compiler.pe.route")
    local executable = require("nupp.compiler.vm.coregraphexecutable")
    local path = paths.tests .. "/compiler/pe/corpus/scalar.nupp"
    local catalog = assert(chunk.describeModule(harness.source(path), path, "@" .. path, "pecorpus"))
    local derived = executable.fromChecked(programgraph.compile(catalog, route.profile()), 8, true, false)
    local s = extended()
    for _, name in ipairs({"Jmp", "Le", "Eq", "Sub"}) do
        addHandler(s, name)
    end
    s.effects = effects(s)
    local ret = opcode("Ret")
    local programs, found = {}, {}
    for _, fn in ipairs(derived.functions) do
        local name = catalog.owners[fn.owner + 1].name
        if SCALAR_BRANCHES[name] then
            found[name] = true
            test(s.graphs[fn.code:byte(1)] ~= nil, name .. " enters compiled code")
            for pc = 0, fn.instructionCount - 1 do
                local op = fn.code:byte(pc * 16 + 1)
                test(op == ret or s.graphs[op] ~= nil, name .. " has a handler at instruction " .. pc)
            end
            for _, input in ipairs(SCALAR_BRANCHES[name]) do
                local regs = {0, 0, 0, 0, 0, 0, 0, 0}
                for index, value in ipairs(input[1]) do
                    regs[index + 1] = immediate(value)
                end
                for cut = 0, fn.instructionCount - 1 do
                    programs[
                        #programs + 1
                    ] = {
                        code = fn.code,
                        remaining = -1,
                        cancelled = 0,
                        status = 0,
                        regs = regs,
                        exitAt = cut,
                        answer = immediate(input[2]),
                        name = name
                    }
                end
            end
        end
    end
    for name in pairs(SCALAR_BRANCHES) do
        test(found[name], "missing scalar function " .. name)
    end
    local rows = agree(s, programs, nil, "scalar prefix and resumed interpreter")
    for index, p in ipairs(programs) do
        local registers = rows[index][1]
        local exit = (registers[6] - 1) * 16
        local label = ("%s case %d, compiled through instruction %d"):format(p.name, index, p.last)
        test.eq(p.code:byte(exit + 1), ret, label .. " reaches a return")
        local result = p.code:byte(exit + 2)
        test.eq(registers[9 + result], p.answer, label .. " returns the scalar answer")
    end
end

function M.test_survey()
    if not os.getenv("NUPP_PE_SURVEY") then
        return
    end
    local s = extended()
    local out = {}
    local graphs = s.graphs
    for _, name in ipairs(ARITHMETIC) do
        out[#out + 1] = name .. " inlined: " .. summary(graphs[opcode(name)])
        local code = graphstage.emit(graphs[opcode(name)], harness.target(s))
        local size = code.bytes and #code.bytes .. " bytes" or #code.words .. " words"
        out[#out + 1] = "  handler: " .. size
    end
    -- Which of the core interpreter's opcodes (nupp.runtime.core.gueststep)
    -- have a handler the step function yields.
    local handlers = require("nupp.compiler.pe.handlers")
    local total, derived = 0, 0
    out[#out + 1] = "\nopcode coverage:"
    for _, name in ipairs({
        "K",
        "Move",
        "Nil",
        "Add",
        "Sub",
        "Lt",
        "Le",
        "Jmp",
        "JmpIf",
        "JmpIfNot",
        "Ret",
        "Not",
        "GetCell",
        "Mul",
        "Mod",
        "Eq",
        "Require",
        "NewClosure",
        "NewCell",
        "SetCell",
        "GetUpval",
        "NewTable",
        "GetIdx",
        "SetIdx",
        "Len",
        "MathFloor",
        "LibCall",
        "CallK",
        "RetN",
        "CallV",
        "RetV",
        "Pcall",
        "XpHandle",
        "Destroy",
        "FrameGet"
    }) do
        total = total + 1
        local okCode, code = pcall(opcode, name)
        local ok, result = false, "no such opcode"
        if okCode then
            ok, result = pcall(function()
                return handlers.derive(s.step, code, s.build).graph
            end)
        end
        if ok then
            derived = derived + 1
            local m = graphstage.measure(result)
            out[
                #out + 1
            ] = (
                "  %-12s derives: %d blocks, %d instructions, %d calls, %d exits"
            ):format(name, m.blocks, m.instructions, m.calls, m.exits)
        else
            out[#out + 1] = ("  %-12s FAILS: %s"):format(name, tostring(result):sub(1, 200))
        end
    end
    out[#out + 1] = ("  %d of %d opcodes derive\n"):format(derived, total)
    harness.write(paths.root .. "/build/pe-graphstage-coverage.txt", table.concat(out, "\n") .. "\n")
    local code = encode({{op = opcode("Add"), a = 1, b = 1, c = 2}, {op = HALT}})
    local g = graphstage.compose(graphs, code, 0, 1, {speculate = true, promote = false})
    out[#out + 1] = "add speculating: " .. summary(g)
    out[#out + 1] = show(g)
    harness.write(paths.root .. "/build/pe-graphstage-survey.txt", table.concat(out, "\n") .. "\n")
end

--- Speculating code that meets what it did not expect leaves to the
--- interpreter, which runs that instruction from its start: the arithmetic
--- loops with a float operand, from the first iteration, and with a sum
--- that outgrows an integer partway through, end as the interpreter ends them.
function M.test_speculation_leaves_to_the_interpreter()
    if not harness.arm64() then
        return
    end
    local s = extended()
    local programs = {}
    for _, w in ipairs(workloads()) do
        if w.name == "sum" or w.name == "sums" then
            -- Floats where the loop adds and compares. (What is no number
            -- at all reaches runtime functions this harness only stubs.)
            for _, unexpected in ipairs({0x3ff8000000000000, 0x4059000000000000}) do
                for _, slot in ipairs({3, 5}) do
                    local p = program(w)
                    p.remaining = 1000
                    p.regs = table.move(p.regs, 1, #p.regs, 1, {})
                    p.regs[slot] = unexpected
                    programs[#programs + 1] = p
                end
            end
            -- A sum that outgrows an immediate integer after some iterations.
            local p = program(w)
            p.remaining = 1000
            p.regs = table.move(p.regs, 1, #p.regs, 1, {})
            p.regs[3] = INT | (1 << 46)
            programs[#programs + 1] = p
        end
    end
    agree(s, programs, {speculate = true}, "leaving")
    agree(s, programs, {speculate = true, integers = true}, "leaving on integers")
    agree(s, programs, nil, "not speculating")
end

local function operations(g, name)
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

local function wrappingSum()
    for _, w in ipairs(workloads()) do
        if w.name == "wsum" then
            return w
        end
    end
    error("missing wrapping sum workload")
end

function M.test_x64_wrapping_sum_uses_byte_displacements()
    local s = extended()
    local g = composed(s, program(wrappingSum()), {machine = graphstage.X86_64, speculate = true})
    local offsets = {}
    for _, b in ipairs(g.blocks) do
        local literals = {}
        for at, op in ipairs(b.op) do
            if op == "NativeConstant" then
                literals[b.dst[at]] = tonumber(b.args[at][1])
            elseif op == "NativeVLoad" then
                local offset = assert(literals[b.args[at][2]])
                test(offset >= -128 and offset <= 127, "each load uses a signed byte displacement")
                offsets[offset] = true
            end
        end
    end
    for offset = -128, 112, 16 do
        test(offsets[offset], "the round loads the vector at byte offset " .. offset)
    end
    local target = harness.target(s, "whole")
    target.machine = graphstage.X86_64
    test(#graphstage.emit(g, target).bytes > 0, "the selector accepts negative offsets")
end

--- A loop that sums an array of integers is compiled to a vector loop and
--- the scalar loop for what is left (the `vectorize` pass), and sums as
--- the interpreter does whatever the count: none, fewer words than one
--- round of the vector loop takes, whole rounds, and rounds and a rest.
function M.test_sums_of_an_array_are_vectorized()
    if not harness.supported() then
        return
    end
    local s = extended()
    local wsum = wrappingSum()
    local programs, counts = {}, {0, 1, 2, 3, 7, 8, 9, 15, 16, 17, 31, 32, 33, 100, harness.DATA_WORDS}
    for i, count in ipairs(counts) do
        local p = program(wsum)
        p.remaining = 3
        p.regs = table.move(p.regs, 1, #p.regs, 1, {})
        p.regs[3] = INT | count
        programs[i] = p
    end
    agree(s, programs, {speculate = true}, "summing")
    agree(s, programs, nil, "summing, not speculating")
    agree(s, programs, {speculate = true, disabled = {vectorize = true}}, "summing, scalar")
    -- The sums are the array's, not only the interpreter's: slot 1 of what
    -- the compiled code leaves.
    local slot = 10
    local runs = harness.runCompiled(s, programs, scratch(), function(p)
        return compiled(s, p, {speculate = true})
    end)
    for i, count in ipairs(counts) do
        local sum = harness.DATA_WORD * (count * (count + 1) // 2)
        test(runs[i][1][slot] == INT | sum & PAYLOAD, "the first " .. count .. " words summed")
    end
    local without = (os.getenv("NUPP_PE_WITHOUT") or ""):find("vectorize", 1, true)
    local g = composed(s, programs[#programs], {speculate = true})
    test((operations(g, "NativeVLoad") > 0) == not without, "the pass takes the loop unless it is left out")
    if not without then
        local code = emit(s, g)
        if code.words then
            local arm = require("nupp.compiler.backend.arm64.encode")
            local words = code.words
            test(
                #words <= WSUM_ARM64_WORD_LIMIT,
                ("wrapping sum emits %d ARM64 instructions with a limit of %d"):format(#words, WSUM_ARM64_WORD_LIMIT)
            )
            local pair = arm.ldp_q(1, 2, 0, 0) & 0xffc00000
            local pairs = 0
            for _, word in ipairs(words) do
                pairs = pairs + (word & 0xffc00000 == pair and 1 or 0)
            end
            test(pairs >= 2, "the native loop loads adjacent vectors in pairs")
        else
            test(code.bytes:find("\x0f\xd4", 1, true) ~= nil, "the native loop adds packed integers")
        end
    end
    g = composed(s, programs[#programs], {speculate = true, disabled = {vectorize = true}})
    test(operations(g, "NativeVLoad") == 0, "left out, the pass leaves the loop scalar")

end

-- `NUPP_PE_DISASSEMBLE=1` writes the `sum` loop (or `NUPP_PE_LOOP`), speculating, as
-- the owned backend's words and as generated C, for a disassembler and clang.
function M.test_disassemble()
    if not os.getenv("NUPP_PE_DISASSEMBLE") then
        return
    end
    local s = extended()
    for _, w in ipairs(workloads()) do
        if w.name == (os.getenv("NUPP_PE_LOOP") or "sum") then
            local p = program(w)
            local g = composed(s, p, os.getenv("NUPP_PE_PLAIN") and {promote = true} or {speculate = true})
            local code = graphstage.emit(g, harness.target(s, "whole"))
            local lines = {".text", ".globl _whole", "_whole:"}
            if code.bytes then
                for at = 1, #code.bytes do
                    lines[#lines + 1] = ("  .byte 0x%02x"):format(code.bytes:byte(at))
                end
            else
                for _, word in ipairs(code.words) do
                    lines[#lines + 1] = ("  .long 0x%08x"):format(word)
                end
            end
            harness.write(paths.root .. "/build/pe-" .. w.name .. "-owned.s", table.concat(lines, "\n") .. "\n")
            harness.write(
                paths.root .. "/build/pe-" .. w.name .. ".c",
                '#include "nuppcore.h"\n' .. harness.renderGraph(g, "whole") .. "\n"
            )
            harness.write(paths.root .. "/build/pe-" .. w.name .. "-graph.txt", show(g) .. "\n")
        end
    end
end

local function least(values)
    table.sort(values)
    return values[1]
end

local function elapsed(row)
    return row[#FIELDS + 1] / row[#FIELDS + 2]
end

local function same(a, b, label)
    for i, field in ipairs(FIELDS) do
        test(a[i] == b[i], label .. " " .. field .. ": " .. tostring(a[i]) .. " and " .. tostring(b[i]))
    end
end

local function measureX64(host)
    local clang, clangVersion = harness.comparisonClang()
    local picked = os.getenv("NUPP_PE_MEASURE_LOOP")
    local ws, programs = {}, {}
    for _, w in ipairs(workloads()) do
        if not picked or picked == w.name then
            ws[#ws + 1], programs[#programs + 1] = w, program(w)
        end
    end
    test(#programs > 0, "NUPP_PE_MEASURE_LOOP does not name a workload")
    local s = extended()
    test(ROUNDS >= 1 and ROUNDS == math.floor(ROUNDS), "NUPP_PE_ROUNDS must be a positive integer")
    local out = {
        "# x86-64 graph stage measurements\n",
        host .. ", " .. clangVersion .. " with `-O2`.\n",
        "Each pair counts reference ticks around the native entry and exit.",
        "Pairs alternate execution order. All graph outputs agree.",
        "Both renderers use the same checked graph.\n",
        "| loop | iterations | mode | pair | first | owned ticks | Clang ticks | owned / Clang |",
        "| --- | ---: | --- | ---: | --- | ---: | ---: | ---: |",
    }
    for _, mode in ipairs({"plain", "speculative"}) do
        local graphs, emitted = {}, {}
        for _, p in ipairs(programs) do
            local g = assert(composed(s, p, {speculate = mode == "speculative"}))
            graphs[p], emitted[p] = g, emit(s, g)
        end

        local function owned()
            return harness.runCompiled(
                s,
                programs,
                scratch(),
                function(p)
                    return emitted[p]
                end,
                true
            )
        end

        local function oracle()
            return harness.runInterpreted(
                s,
                programs,
                scratch(),
                function(p)
                    return graphs[p]
                end,
                clang
            )
        end

        for round = 1, ROUNDS do
            local ownedRuns, clangRuns
            local ownedFirst = round % 2 == 1
            if ownedFirst then
                ownedRuns, clangRuns = owned(), oracle()
            else
                clangRuns, ownedRuns = oracle(), owned()
            end
            for i, w in ipairs(ws) do
                local a, b = ownedRuns[i][1], clangRuns[i][1]
                local label = w.name .. " " .. mode
                same(a, b, label)
                local ownedTicks, clangTicks = a[#FIELDS + 1], b[#FIELDS + 1]
                test(ownedTicks > 0 and clangTicks > 0, label .. ": both counters advance")
                out[
                    #out + 1
                ] = (
                    "| %s | %d | %s | %d | %s | %d | %d | %.3f |"
                ):format(
                    w.name,
                    w.iterations or ITERATIONS,
                    mode,
                    round,
                    ownedFirst and "owned" or "Clang",
                    ownedTicks,
                    clangTicks,
                    ownedTicks / clangTicks
                )
            end
        end
    end
    harness.write(REPORT, table.concat(out, "\n") .. "\n")
end

function M.rejectsSuffixedClangVersions()
    local pin = assert(harness.source(paths.root .. "/scripts/toolchain.pins"):match("BACKEND_CLANG_VERSION=(%S+)"))

    local function check(version)
        return pcall(harness.comparisonClang, function(command)
            if command == "command -v clang" then
                return 0, "/tools/clang\n"
            end
            test.eq(command, "'/tools/clang' --version")

            return 0, "clang version " .. version .. "\nTarget: fixture\n"
        end)
    end

    local accepted, executable = check(pin)
    test.eq(accepted, true)
    test.eq(executable, "/tools/clang")
    for _, suffix in ipairs({"git", "-rc1", "0"}) do
        local passed, reason = check(pin .. suffix)
        test.eq(passed, false, reason)
        test.contains(tostring(reason), "requires Clang " .. pin)
    end
end

function M.test_measure()
    local x64 = harness.x64Host()
    if x64 then
        if FULL then
            measureX64(x64)
        end
        return
    end
    if not harness.arm64() then
        return
    end
    local clang, clangVersion
    if FULL then
        clang, clangVersion = harness.comparisonClang()
    end
    local s = extended()
    local ws = workloads()
    local programs = {}
    for i, w in ipairs(ws) do
        programs[i] = program(w)
    end
    local out = {
        "# Graph stage prototype measurements\n",
        FULL and "" or "Smoke run. Set `NUPP_PE_MEASURE=1` to report timings.\n"
    }
    -- What the graph stage makes of each loop.
    out[#out + 1] = "## Graphs\n"
    out[#out + 1] = "Graph instructions, and how many touch the frame's windows, per whole loop."
    out[#out + 1] = "Handlers is the sum over the loop's instructions of their unspecialized handler graphs.\n"
    out[
        #out + 1
    ] = "| loop | bytecode | graph | instructions | slot reads | slot writes | instruction reads | calls | exits |"
    out[#out + 1] = "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
    local phases, words = {}, {}
    for i, w in ipairs(ws) do
        local sum = {instructions = 0, slotReads = 0, slotWrites = 0, programLoads = 0, calls = 0, exits = 0}
        for _, ins in ipairs(w.body) do
            for k, v in pairs(graphstage.measure(s.graphs[ins.op])) do
                sum[k] = (sum[k] or 0) + v
            end
        end
        local rows = {
            {"handlers", sum},
            {
                "composed, window in memory",
                graphstage.measure(
                    composed(s, programs[i], {
                        promote = false
                    })
                )
            },
            {"composed, window promoted", graphstage.measure((composed(s, programs[i])))},
            {"composed, speculating", graphstage.measure((composed(s, programs[i], {speculate = true})))}
        }
        for _, row in ipairs(rows) do
            local m = row[2]
            out[
                #out + 1
            ] = (
                "| %s | %d | %s | %d | %d | %d | %d | %d | %d |"
            ):format(
                w.name,
                #w.body,
                row[1],
                m.instructions,
                m.slotReads,
                m.slotWrites,
                m.programLoads,
                m.calls,
                m.exits
            )
        end
        phases[i] = {}
        local made
        for _ = 1, COMPILES do
            made = compiled(s, programs[i], {speculate = true}, phases[i])
        end
        words[i] = #made.words
    end
    out[#out + 1] = "\n## Compile time\n"
    out[#out + 1] = "Milliseconds of processor time per loop by pass, the compiler running as bytecode."
    out[#out + 1] = "Compose is the graph stage, speculating; the rest is the owned backend.\n"
    local PASSES = {"compose", "lower", "allocate", "select"}
    out[#out + 1] = "| loop | words | " .. table.concat(PASSES, " | ") .. " | us per word |"
    out[#out + 1] = "|" .. string.rep(" --- |", #PASSES + 3)
    for i, w in ipairs(ws) do
        local row, total = {w.name, tostring(words[i])}, 0
        for _, pass in ipairs(PASSES) do
            local seconds = (phases[i][pass] or 0) / COMPILES
            total = total + seconds
            row[#row + 1] = ("%.2f"):format(seconds * 1e3)
        end
        row[#row + 1] = ("%.1f"):format(total * 1e6 / words[i])
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end
    out[#out + 1] = "\n## Runtime calls that only read\n"
    local names = {}
    for name, effect in pairs(s.effects) do
        names[#names + 1] = "- `" .. name .. "`: " .. (effect or "may write")
    end
    table.sort(names)
    out[#out + 1] = table.concat(names, "\n")
    out[#out + 1] = "\n## Graph stage passes\n"
    out[#out + 1] = "The full pipeline over each loop, speculating: each pass's runs, changes and milliseconds."
    out[#out + 1] = "Quick is the instructions the `quick` pipeline leaves, full what the full one does.\n"
    local names = {}
    for name in pairs(graphstage.PASSES) do
        names[#names + 1] = name
    end
    table.sort(names)
    out[#out + 1] = "| loop | quick | full | rounds | work | " .. table.concat(names, " | ") .. " |"
    out[#out + 1] = "|" .. string.rep(" --- |", #names + 5)
    for i, w in ipairs(ws) do
        local g, report = composed(s, programs[i], {speculate = true}, true)
        local quick = composed(s, programs[i], {speculate = true, pipeline = "quick"}, true)
        local row = {
            w.name,
            tostring(graphstage.measure(quick).instructions),
            tostring(graphstage.measure(g).instructions),
            tostring(report.rounds),
            tostring(report.work)
        }
        for _, name in ipairs(names) do
            local e = report.passes[name]
            row[#row + 1] = e and ("%d, %d, %.2f"):format(e.runs, e.changes, e.seconds * 1e3) or ""
        end
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end
    -- Each backend renders the very same graph for both compilation modes.
    local plain, speculative = {}, {}
    for _, p in ipairs(programs) do
        plain[p] = assert(composed(s, p))
        speculative[p] = assert(composed(s, p, {speculate = true}))
    end
    local kinds = {
        {
            "interpreter",
            function(dir)
                return harness.runInterpreted(s, programs, dir, nil, clang)
            end
        },
        {
            "interpreter, owned backend",
            function(dir)
                return harness.runCompiled(s, programs, dir)
            end
        },
        {
            "per-instruction C",
            function(dir)
                return harness.runInterpreted(s, programs, dir, true, clang)
            end
        },
        {
            "graph stage, owned backend",
            function(dir)
                return harness.runCompiled(s, programs, dir, function(p)
                    return emit(s, plain[p])
                end)
            end
        },
        {
            "graph stage, in memory, owned backend",
            function(dir)
                return harness.runCompiled(s, programs, dir, function(p)
                    return compiled(s, p, {promote = false})
                end)
            end
        },
        {
            "graph stage, clang",
            function(dir)
                return harness.runInterpreted(
                    s,
                    programs,
                    dir,
                    function(p)
                        return plain[p]
                    end,
                    clang
                )
            end
        },
        {
            "graph stage, speculating, owned backend",
            function(dir)
                return harness.runCompiled(s, programs, dir, function(p)
                    return emit(s, speculative[p])
                end)
            end
        },
        {
            "graph stage, speculating, clang",
            function(dir)
                return harness.runInterpreted(
                    s,
                    programs,
                    dir,
                    function(p)
                        return speculative[p]
                    end,
                    clang
                )
            end
        }
    }
    local samples = {}
    for k in ipairs(kinds) do
        samples[k] = {}
        for i in ipairs(ws) do
            samples[k][i] = {}
        end
    end
    local reference
    for _ = 1, ROUNDS do
        for k, kind in ipairs(kinds) do
            local runs = kind[2](scratch())
            reference = reference or runs
            for i, w in ipairs(ws) do
                same(runs[i][1], reference[i][1], w.name .. " as " .. kind[1])
                samples[k][i][#samples[k][i] + 1] = elapsed(runs[i][1])
            end
        end
    end
    if not FULL then
        harness.write(REPORT, table.concat(out, "\n") .. "\n")
        return
    end
    out[#out + 1] = "\n## Run time\n"
    out[#out + 1] = clangVersion .. " with `-O2`.\n"
    out[
        #out + 1
    ] = "Nanoseconds per iteration, the least of "
        .. ROUNDS
        .. " runs of "
        .. ITERATIONS
        .. " iterations, by the virtual counter around the run."
    out[#out + 1] = "`wsum` is per word summed: an iteration sums " .. harness.DATA_WORDS .. " of them."
    out[#out + 1] = "The interpreter is the shipped handlers as generated C (`clang -O2`), and through the"
    out[#out + 1] = "owned backend the derived handlers, dispatched through the table.\n"
    local header = {"loop", "instructions"}
    for _, kind in ipairs(kinds) do
        header[#header + 1] = kind[1]
    end
    header[#header + 1] = "interpreter / graph stage"
    header[#header + 1] = "interpreter / speculating"
    header[#header + 1] = "owned / clang"
    header[#header + 1] = "speculating owned / clang"
    out[#out + 1] = "| " .. table.concat(header, " | ") .. " |"
    out[#out + 1] = "|" .. string.rep(" --- |", #header)
    for i, w in ipairs(ws) do
        local row, ns = {w.name, tostring(#w.body)}, {}
        for k in ipairs(kinds) do
            ns[k] = least(samples[k][i]) / ((w.iterations or ITERATIONS) * (w.elements or 1)) * 1e9
            -- A word summed takes a small part of a nanosecond.
            row[#row + 1] = (w.elements and "%.5f" or "%.2f"):format(ns[k])
        end
        row[#row + 1] = ("%.2f"):format(ns[1] / ns[4])
        row[#row + 1] = ("%.2f"):format(ns[1] / ns[7])
        local ratioFormat = w.elements and "%.4f" or "%.2f"
        row[#row + 1] = ratioFormat:format(ns[4] / ns[6])
        row[#row + 1] = ratioFormat:format(ns[7] / ns[8])
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end
    local _, machine = harness.shellRun("sysctl -n machdep.cpu.brand_string; uname -sm")
    out[#out + 1] = "\nMachine: " .. machine:gsub("\n", " ")
    harness.write(REPORT, table.concat(out, "\n") .. "\n")
end

--- Loops compiled by a compile service, one long-lived worker sent the
--- handler graphs once, are the code the task itself would have compiled,
--- and run as the interpreter does. `build/pe-background.md` records what
--- the task that asked was held for, against compiling itself.
function M.test_background()
    if not harness.arm64() then
        return
    end
    local background = require("nupp.compiler.pe.background")
    local service = require("nupp.compiler.pe.backgroundservice")
    local s = extended()
    local ws = workloads()
    local options = {speculate = true}
    local now = os.monotonic or function()
        return os.time() * 1000
    end
    local programs, requests = {}, {}
    for i, w in ipairs(ws) do
        programs[i] = program(w)
        local p = programs[i]
        -- Only the first request carries the graphs.
        requests[
            i
        ] = background.request(
            "handlers",
            i == 1 and s.graphs or nil,
            p.code,
            0,
            #p.code // 16 - 1,
            options,
            s.callees or harness.CALLEES,
            s.dispatch
        )
    end
    -- The task compiles them itself.
    local inline, inlineMs = {}, {}
    for i, request in ipairs(requests) do
        local started = now()
        inline[i] = background.result(background.compile(request))
        inlineMs[i] = now() - started
    end
    -- The service compiles them.
    local timings = {}
    local answers = service.session(requests, now, timings)
    local out = {
        "# Compiling on a worker\n",
        "Milliseconds by the wall clock. One long-lived worker compiles each loop in turn; the first",
        "request carries the handler graphs, which the worker keeps. Held is how long sending the",
        "request kept the task that asked.\n",
        "| loop | request bytes | task compiles it | held | service answers after | words |",
        "| --- | --- | --- | --- | --- | --- |"
    }
    local made = {}
    for i, w in ipairs(ws) do
        local answered = background.result(answers[i])
        test(answered.missing == nil, w.name .. ": the service kept the graphs")
        test(#answered.code.words == #inline[i].code.words, w.name .. ": the service's code is as long")
        for at, word in ipairs(inline[i].code.words) do
            if answered.code.words[at] ~= word then
                test(false, w.name .. ": word " .. at .. " differs from the service")
                break
            end
        end
        test(answered.report.rounds == inline[i].report.rounds, w.name .. ": the report crosses")
        made[programs[i]] = answered.code
        out[
            #out + 1
        ] = (
            "| %s | %d | %.0f | %.1f | %.0f | %d |"
        ):format(w.name, #requests[i], inlineMs[i], timings[i].held, timings[i].total, #answered.code.words)
    end
    -- The service's code runs as the interpreter does.
    local dir = scratch()
    local expected = harness.runInterpreted(s, programs, dir)
    local actual = harness.runCompiled(s, programs, dir, function(p)
        return made[p]
    end)
    for p in ipairs(programs) do
        for i, field in ipairs(FIELDS) do
            test(actual[p][1][i] == expected[p][1][i], ws[p].name .. " from the service: " .. field)
        end
    end
    harness.write(paths.root .. "/build/pe-background.md", table.concat(out, "\n") .. "\n")
end

return M
