-- The bridge and interpreter harness the baseline stitching tests share:
-- the derived templates, generated programs, a bundle running stitched code
-- through the bridge's bundle loader, and the shipped interpreter's handlers
-- run as generated C over the same programs. Both sides call the same
-- stand-ins for the runtime operations the handlers call, and both run a
-- program in slices when it has one: each run after the first resumes where
-- the charge parked the task, with the window it left.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local cleanup = require("nupp.compiler.vm.nativecleanup")
local lower = require("nupp.compiler.vm.lower")
local service = require("nupp.compiler.vm.nativeservice")
local guestbuild = require("nupp.core.guestbuild")
local transport = require("nupp.core.transportbundle")
local targetlayout = require("nupp.compiler.targetlayout")
local opcodes = require("nupp.compiler.vm.opcodes")
local arm = require("nupp.compiler.s0.arm64")
local coreform = require("nupp.compiler.pe.coreform")
local handlers = require("nupp.compiler.pe.handlers")
local handlergraph = require("nupp.compiler.cemit.handlergraph")
local codetemplate = require("nupp.compiler.pe.codetemplate")
local loader = require("nupp.compiler.pe.templateloader")
local stitcher = require("nupp.compiler.pe.stitch")
local H = {}

local DERIVED = {"Move", "Nil", "Not", "JmpIf", "JmpIfNot", "GetCell"}
local HANDLERS = "nupp.runtime.core.guesthandlers"
local SOURCE = paths.root .. "/src/"
local env = environment.new(paths.root, {cache = false, config = {include = {"src"}}})
local CELL = 0xfffc000000004000
local CELL_BODY = 0x1234
local UNLIMITED = -1
local CALLEES = {
    ["nupp.runtime.core.guestops.charge"] = true,
    ["nupp.runtime.core.guestops.fail"] = true,
    ["nupp.runtime.core.guestops.cellHeader"] = true
}
-- The window's initial words: tagged values of each kind the opcodes test.
local WORDS = {
    0x7ff9000000000000,
    0x7ffa000000000000,
    0x7ffb000000000000,
    0,
    1,
    CELL,
    0x7ff8000000000000,
    0x123456789abcdef0
}

local function source(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local function modulePath(name)
    return SOURCE .. name:gsub("%.", "/") .. ".nupp"
end

local function opcode(name)
    for index, candidate in ipairs(opcodes.names()) do
        if candidate == name then
            return index - 1
        end
    end
    error("no opcode " .. name)
end

local state

-- The step function, the runtime's service closure, the derived graphs and
-- their templates: one build's work, shared by every test here.
local function built()
    if state then
        return state
    end
    local path = modulePath(handlers.STEP_MODULE)
    local parsed = parser.parse(source(path), path)
    for _, diagnostic in ipairs(checker.check(parsed, path, env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end
    local m = coreform.desugar(parsed.root, path)
    local constants = {}
    for _, name in ipairs(m.requires) do
        local p = modulePath(name)
        local file = io.open(p, "rb")
        if file then
            file:close()
            constants[name] = coreform.exportedConstants(parser.parse(source(p), p).root)
        end
    end
    local fixtures, roots, handlerRoots = guestbuild.runtimeUnits(paths.root, false)
    local build = service.buildUnits(fixtures, roots, handlerRoots)
    local closure = service.closure(build.catalog)
    local templates, handles = {}, {}
    for _, name in ipairs(DERIVED) do
        local code = opcode(name)
        templates[
            code
        ] = codetemplate.build(handlers.derive(m, code, constants, closure).graph, code, "template_" .. name)
        handles[code] = loader.loadCode(templates[code], {opcode = code, callees = CALLEES})
    end
    local heap = build.session.module("nupp.runtime.vm.heap").checkedExports.types.Header
    local context = constants["nupp.runtime.core.context"]
    state = {
        build = build,
        constants = constants,
        templates = templates,
        handles = handles,
        dispatch = context.DISPATCH_TABLE.value,
        serviceScope = context.SERVICE_SCOPE.value,
        scopeError = closure.layout.offsets.error,
        auxPtr = assert(targetlayout.of(heap, "aarch64-apple-darwin")).offsets.auxPtr
    }

    return state
end

-- A program: instructions of 16 bytes, opcode, two register operands and a
-- signed branch displacement in instructions.
local function encode(program)
    local parts = {}
    for _, ins in ipairs(program) do
        local d = (ins.d or 0) & 0xffffffff
        parts[
            #parts + 1
        ] = string.char(
            ins.op,
            ins.a or 0,
            ins.b or 0,
            0,
            d & 255,
            (d >> 8) & 255,
            (d >> 16) & 255,
            d >> 24
        ) .. string.rep("\0", 8)
    end

    return table.concat(parts)
end

local HALT = 0 -- K: an opcode no template covers, so the code exits to it.

-- Deterministic programs over the derived opcodes. Every instruction but the
-- last may branch anywhere in the program; the last one, and some others, are
-- exits.
local function generate(seed, count)
    local x = seed

    local function rand(n)
        x = (x * 1103515245 + 12345) % 2147483648
        return x % n
    end

    local programs = {}
    for p = 1, count do
        local n = 3 + rand(12)
        local program = {}
        local backward = false
        for i = 0, n - 2 do
            local pick = rand(13)
            local ins
            if pick < 2 then
                ins = {op = opcode("Move"), a = rand(8), b = rand(8)}
            elseif pick < 3 then
                ins = {op = opcode("Nil"), a = rand(8)}
            elseif pick < 5 then
                ins = {op = opcode("Not"), a = rand(8), b = rand(8)}
            elseif pick < 9 then
                local target = rand(n)
                backward = backward or target <= i
                ins = {op = opcode(pick < 7 and "JmpIf" or "JmpIfNot"), a = rand(8), d = target - (i + 1)}
            elseif pick < 10 then
                ins = {op = opcode("GetCell"), a = rand(8), b = rand(8)}
            elseif pick < 11 then
                ins = {op = opcode("Not"), a = rand(8), b = rand(8)}
            elseif pick < 12 then
                ins = {op = HALT}
            else
                ins = {op = opcode("Move"), a = rand(8), b = 5}
            end
            program[#program + 1] = ins
        end
        program[#program + 1] = {op = HALT}
        local budgets = {0, 1, 4, 40}
        local remaining = backward and budgets[1 + rand(4)] or (rand(2) == 0 and UNLIMITED or budgets[1 + rand(4)])
        local regs = {}
        for i = 1, 8 do
            regs[i] = WORDS[1 + rand(8)]
        end
        programs[
            p
        ] = {
            code = encode(program),
            remaining = remaining,
            cancelled = rand(8) == 0 and 1 or 0,
            status = rand(8) == 0 and 1 or 0,
            regs = regs
        }
    end

    return programs
end

-- What a run leaves, in this order, on both sides.
local FIELDS = {
    "result",
    "remaining",
    "cancelled",
    "status",
    "error",
    "exit",
    "charges",
    "fails",
    "r0",
    "r1",
    "r2",
    "r3",
    "r4",
    "r5",
    "r6",
    "r7",
    "quantum"
}

local function shellRun(command)
    local pipe = assert(io.popen(command .. " 2>&1; echo __exit__:$?"))
    local output = pipe:read("a")
    pipe:close()
    return tonumber(output:match("__exit__:(%d+)%s*$")), (output:gsub("__exit__:%d+%s*$", ""))
end

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

-- Scratch layout of a bridge run.
local CTX, TABLE, SCOPE, FRAME, HEADER, BODY, VARS = 0x1000, 0x2000, 0x3000, 0x4000, 0x5000, 0x5800, 0x6000
local QUANTUM, CHARGES, FAILS, EXIT, CELLVALUE = VARS, VARS + 8, VARS + 16, VARS + 24, VARS + 32
local SPILL, SCRATCH = 0x10000, 0x100000
local INPUT_WORDS = 13
-- The statuses guestops.charge leaves (nupp.runtime.core.context).
local CANCELLED_STATUS, QUANTUM_STATUS = 3, 7
-- The most slices one program runs in.
local SLICES = 24

local function addOffset(words, rd, rn, bytes)
    local high, low = bytes >> 12, bytes & 4095
    if high ~= 0 then
        words[#words + 1] = arm.add_imm(64, rd, rn, high, 1)
        rn = rd
    end
    words[#words + 1] = arm.add_imm(64, rd, rn, low, 0)
end

local function constant(words, rd, value)
    words[#words + 1] = arm.movz(64, rd, value & 0xffff, 0)
    for half = 1, 3 do
        words[#words + 1] = arm.movk(64, rd, (value >> (half * 16)) & 0xffff, half)
    end
end

-- A bundle running `stitched` once over `program`'s instructions: a C-boundary
-- entry that lays out the frame, context, dispatch table and service scope,
-- the stitched function, an exit handler every opcode dispatches to, the
-- runtime operations the templates call, and the instructions.
local function bundle(s, stitched, code)
    local w = {}

    local function emit(word)
        w[#w + 1] = word
        return #w
    end

    -- C boundary: x0 packet, x1 output.
    emit(arm.sub_imm(64, 31, 31, 176, 0))
    for reg = 19, 29, 2 do
        emit(arm.stp(64, reg, reg + 1, 31, (reg - 19) * 8, 0))
    end
    for reg = 8, 14, 2 do
        emit(arm.stp_fp(64, reg, reg + 1, 31, 96 + (reg - 8) * 8, 0))
    end
    emit(arm.str(8, 1, 31, 160))
    emit(arm.ldr(8, 19, 0, 40))
    emit(arm.ldr(8, 20, 0, 72))
    addOffset(w, 23, 19, SPILL)
    -- Context: budget, cancellation, status, dispatch table, service scope.
    emit(arm.ldr(8, 9, 20, 0))
    emit(arm.str(8, 9, 19, CTX + 0))
    emit(arm.ldr(8, 9, 20, 8))
    emit(arm.str(8, 9, 19, CTX + 8))
    emit(arm.ldr(8, 9, 20, 16))
    emit(arm.str(8, 9, 19, CTX + 16))
    addOffset(w, 9, 19, TABLE)
    emit(arm.str(8, 9, 19, CTX + s.dispatch))
    addOffset(w, 10, 19, SCOPE)
    emit(arm.str(8, 10, 19, CTX + s.serviceScope))
    local haltAdr = emit(0)
    for op = 0, 255 do
        emit(arm.str(8, 10, 9, op * 8))
    end
    -- The cell every GetCell may read.
    addOffset(w, 9, 19, BODY)
    emit(arm.str(8, 9, 19, HEADER + s.auxPtr))
    constant(w, 9, CELL_BODY)
    emit(arm.str(8, 9, 19, BODY))
    constant(w, 9, CELL)
    emit(arm.str(8, 9, 19, CELLVALUE))
    -- The window.
    for i = 0, 7 do
        emit(arm.ldr(8, 9, 20, (5 + i) * 8))
        emit(arm.str(8, 9, 19, FRAME + 32 + i * 8))
    end
    -- The instruction the run enters at, input word 3, and its code.
    emit(arm.ldr(8, 9, 20, 24))
    local tableAdr = emit(0)
    emit(arm.memory64(false, 11, 10, 9))
    local baseAdr = emit(0)
    emit(arm.add_reg(64, 12, 12, 11, 0))
    local entryAdr = emit(0)
    emit(arm.add_reg(64, 0, 0, 9, 4))
    addOffset(w, 1, 19, FRAME + 32)
    emit(arm.movz(64, 2, 0x10, 0))
    emit(arm.movz(64, 3, 0x20, 0))
    addOffset(w, 4, 19, CTX)
    addOffset(w, 5, 19, FRAME)
    emit(arm.blr(12))
    -- Outputs, in FIELDS order.
    emit(arm.ldr(8, 16, 31, 160))
    emit(arm.str(8, 0, 16, 0))
    for at, offset in ipairs({CTX + 0, CTX + 8, CTX + 16, SCOPE + s.scopeError, EXIT, CHARGES, FAILS}) do
        emit(arm.ldr(8, 9, 19, offset))
        emit(arm.str(8, 9, 16, at * 8))
    end
    for i = 0, 7 do
        emit(arm.ldr(8, 9, 19, FRAME + 32 + i * 8))
        emit(arm.str(8, 9, 16, (8 + i) * 8))
    end
    -- Where the charge parked the task: one past its instruction, or zero.
    emit(arm.ldr(8, 9, 19, QUANTUM))
    emit(arm.cbz(64, 9, 6 * 4))
    local quantumAdr = emit(0)
    emit(arm.sub_reg(64, 9, 9, 10, 0))
    emit(arm.ubfm(64, 9, 9, 4, 63))
    emit(arm.add_imm(64, 9, 9, 1, 0))
    emit(arm.str(8, 9, 16, 16 * 8))
    emit(arm.movz(64, 0, 0, 0))
    for reg = 8, 14, 2 do
        emit(arm.ldp_fp(64, reg, reg + 1, 31, 96 + (reg - 8) * 8, 0))
    end
    for reg = 19, 29, 2 do
        emit(arm.ldp(64, reg, reg + 1, 31, (reg - 19) * 8, 0))
    end
    emit(arm.add_imm(64, 31, 31, 176, 0))
    emit(arm.ret(30))
    local symbols = {}
    -- guestops.charge(ctx, frame, pc, scope), as a scheduled task's slice
    -- runs out: a status already set stops the task, cancellation fails it,
    -- and an empty budget parks it at `pc`, as guestops.charge records it.
    symbols["nupp.runtime.core.guestops.charge"] = #w * 4
    emit(arm.ldr(8, 9, 19, CHARGES))
    emit(arm.add_imm(64, 9, 9, 1, 0))
    emit(arm.str(8, 9, 19, CHARGES))
    emit(arm.ldr(8, 9, 0, 16))
    emit(arm.cbnz(64, 9, 11 * 4))
    emit(arm.ldr(8, 9, 0, 8))
    emit(arm.cbz(64, 9, 4 * 4))
    emit(arm.movz(64, 9, CANCELLED_STATUS, 0))
    emit(arm.str(8, 9, 3, s.scopeError))
    emit(arm.b(6 * 4))
    emit(arm.ldr(8, 9, 0, 0))
    emit(arm.cbnz(64, 9, 6 * 4))
    emit(arm.movz(64, 9, QUANTUM_STATUS, 0))
    emit(arm.str(8, 9, 0, 16))
    emit(arm.str(8, 2, 19, QUANTUM))
    emit(arm.movz(64, 0, 0, 0))
    emit(arm.ret(30))
    emit(arm.movz(64, 0, 1, 0))
    emit(arm.ret(30))
    -- guestops.fail(ctx, frame, pc, status, scope): counted, the status recorded.
    symbols["nupp.runtime.core.guestops.fail"] = #w * 4
    emit(arm.ldr(8, 9, 19, FAILS))
    emit(arm.add_imm(64, 9, 9, 1, 0))
    emit(arm.str(8, 9, 19, FAILS))
    emit(arm.str(8, 3, 4, s.scopeError))
    emit(arm.ret(30))
    -- guestops.cellHeader(value): the header of the one cell, or zero.
    symbols["nupp.runtime.core.guestops.cellHeader"] = #w * 4
    emit(arm.ldr(8, 9, 19, CELLVALUE))
    addOffset(w, 10, 19, HEADER)
    emit(arm.cmp_reg(64, 0, 9))
    emit(arm.csel(64, 0, 10, 31, 0))
    emit(arm.ret(30))
    -- The exit handler: records one past the instruction it was given.
    local halt = #w * 4
    local bytecodeAdr = emit(0)
    emit(arm.sub_reg(64, 9, 0, 9, 0))
    emit(arm.ubfm(64, 9, 9, 4, 63))
    emit(arm.add_imm(64, 9, 9, 1, 0))
    emit(arm.str(8, 9, 19, EXIT))
    emit(arm.movz(64, 0, 7, 0))
    emit(arm.ret(30))
    while #w % 4 ~= 0 do
        emit(arm.brk(0))
    end
    local codeAt = #w * 4
    local bytecodeAt = codeAt + #stitched.words * 4
    while bytecodeAt % 16 ~= 0 do
        bytecodeAt = bytecodeAt + 4
    end
    for _, word in ipairs(stitcher.place(stitched, codeAt, bytecodeAt, symbols)) do
        emit(word)
    end
    while #w * 4 < bytecodeAt do
        emit(arm.brk(0))
    end
    -- After the instructions, each one's entry: its stitched code, or the
    -- exit handler for one no template covers.
    local count = #code // 16
    local tableAt = bytecodeAt + #code
    local entries = {}
    for i = 0, count - 1 do
        local offset = stitched.entries[i] and codeAt + stitched.entries[i] * 4 or halt
        local b = {}
        for at = 0, 7 do
            b[at + 1] = string.char((offset >> (at * 8)) & 255)
        end
        entries[#entries + 1] = table.concat(b)
    end
    w[haltAdr] = arm.adr(10, halt - (haltAdr - 1) * 4)
    w[bytecodeAdr] = arm.adr(9, bytecodeAt - (bytecodeAdr - 1) * 4)
    w[tableAdr] = arm.adr(10, tableAt - (tableAdr - 1) * 4)
    w[baseAdr] = arm.adr(12, -(baseAdr - 1) * 4)
    w[entryAdr] = arm.adr(0, bytecodeAt - (entryAdr - 1) * 4)
    w[quantumAdr] = arm.adr(10, bytecodeAt - (quantumAdr - 1) * 4)
    local bytes = {}
    for i, word in ipairs(w) do
        bytes[i] = string.char(word & 255, (word >> 8) & 255, (word >> 16) & 255, (word >> 24) & 255)
    end

    return transport.encode(
        "aarch64",
        0,
        table.concat(bytes) .. code .. table.concat(entries),
        string.rep("\0", 8),
        SCRATCH,
        #FIELDS
    )
end

local function words(values)
    local out = {}
    for i, v in ipairs(values) do
        local b = {}
        for at = 0, 7 do
            b[at + 1] = string.char((v >> (at * 8)) & 255)
        end
        out[i] = table.concat(b)
    end

    return table.concat(out)
end

local function unwords(bytes)
    local out = {}
    for i = 1, #bytes // 8 do
        local v = 0
        for at = 8, 1, -1 do
            v = v << 8 | bytes:byte((i - 1) * 8 + at)
        end
        out[i] = v
    end

    return out
end

local function bridge()
    local given = os.getenv("NUPP_CORE_BRIDGE")
    if given then
        return given
    end
    local status, output = shellRun("sh " .. quote(paths.root .. "/scripts/core-bridge"))
    assert(status == 0, "bridge build failed: " .. output)

    return assert(output:match("([^\r\n]+)\r?\n?$")) .. "/nupp-core"
end

-- A run's input: budget, cancellation, status, the instruction it enters at,
-- the cell, the window.
local function inputOf(program, entry, regs)
    regs = regs or program.regs
    local values = {program.remaining, program.cancelled, program.status, entry or 0, CELL}
    for i = 1, 8 do
        values[#values + 1] = regs[i]
    end
    assert(#values == INPUT_WORDS)

    return values
end

-- Each program stitched whole and run on the bridge from its first
-- instruction. A program with a `slice` runs again, from where the charge
-- parked it with the window it left, on a fresh slice, until it does not
-- park: the answer is one row per run.
local function runStitched(s, programs, dir)
    local tool = bridge()
    local results = {}
    for p, program in ipairs(programs) do
        local last = #program.code // 16 - 1
        local stitched = stitcher.stitch(s.handles, program.code, 0, last, s.dispatch)
        local path = dir .. "/p" .. p
        write(path .. ".bundle", bundle(s, stitched, program.code))
        local rows, entry, regs, run = {}, program.entry or 0, program.regs, program
        for _ = 1, SLICES do
            write(path .. ".in", words(inputOf(run, entry, regs)))
            local status, text = shellRun(
                (
                    "%s %s %s %s"
                ):format(quote(tool), quote(path .. ".bundle"), quote(path .. ".in"), quote(path .. ".out"))
            )
            test(status == 0, "program " .. p .. " on the bridge: " .. text)
            local row = unwords(source(path .. ".out"))
            rows[#rows + 1] = row
            if not program.slice or row[4] ~= QUANTUM_STATUS then
                break
            end
            entry, regs = row[17] - 1, table.move(row, 9, 16, 1, {})
            run = {remaining = program.slice, cancelled = 0, status = 0}
        end
        results[p] = rows
    end

    return results
end

local shippedGraphs = {}

local function shipped(s, name)
    if shippedGraphs[name] == nil then
        local owner
        for _, candidate in ipairs(service.owners(s.build.catalog)) do
            if candidate.scope.name == HANDLERS and candidate.name == name then
                owner = candidate
            end
        end
        assert(owner, "no shipped handler " .. name)
        owner.nativeABI = "handler"
        local options = service.options(s.build.catalog, owner)
        local profile = service.needsCleanup(service.signature(owner, options)) and cleanup.profile(nativegraph)
            or nativegraph
        shippedGraphs[name] = lower.functionGraph(owner, options, profile)
    end

    return shippedGraphs[name]
end

local ORACLE = [==[
#include <stdio.h>
#include <string.h>
#include "nuppcore.h"

DECLARATIONS
static uint64_t context[32];
static uint64_t scope[16];
static uint64_t cellHeaderBytes[4];
static uint64_t cellBody[1] = {CELL_BODY};
static uint64_t charges, fails, exitAt;
static const uint8_t *quantum;
static const uint8_t *codeBase;

uint64_t guestops_charge (void *ctx, void *frame, void *pc, void *s) {
  (void)frame;
  uint64_t *words = ctx;
  charges++;
  if (words[2] != 0) {
    return 0;
  }
  if (words[1] != 0) {
    ((uint64_t *)s)[SCOPE_ERROR / 8] = CANCELLED_STATUS;
    return 0;
  }
  if (words[0] != 0) {
    return 1;
  }
  words[2] = QUANTUM_STATUS;
  quantum = pc;
  return 0;
}

void guestops_fail (void *ctx, void *frame, void *pc, uint64_t status, void *s) {
  (void)ctx; (void)frame; (void)pc;
  fails++;
  ((uint64_t *)s)[SCOPE_ERROR / 8] = status;
}

uint64_t guestops_cellHeader (uint64_t value) {
  return value == CELL ? (uint64_t)(uintptr_t)cellHeaderBytes : 0;
}

static NUPP_HANDLER uint64_t recorder (void *pc, void *regs, void *ints, void *floats, void *ctx, void *frame) {
  (void)regs; (void)ints; (void)floats; (void)ctx; (void)frame;
  exitAt = (uint64_t)(((const uint8_t *)pc - codeBase) / 16) + 1;
  return 7;
}

PROGRAMS

int main (void) {
  static nupp_handler table[256];
  static uint64_t frame[4 + 8];
  for (unsigned p = 0; p < sizeof programs / sizeof programs[0]; p++) {
    const Program *g = &programs[p];
    for (int i = 0; i < 256; i++) {
      table[i] = recorder;
    }
    TABLE
    uint64_t *regs = frame + 4;
    for (int i = 0; i < 8; i++) {
      regs[i] = g->input[5 + i];
    }
    uint64_t entry = g->entry, remaining = g->input[0], cancelled = g->input[1], status = g->input[2];
    codeBase = g->code;
    for (int slice = 0; slice < SLICES; slice++) {
      memset(context, 0, sizeof context);
      memset(scope, 0, sizeof scope);
      nupp_handler *pointer = table;
      void *service = scope;
      memcpy((uint8_t *)context + DISPATCH, &pointer, sizeof pointer);
      memcpy((uint8_t *)context + SERVICE_SCOPE, &service, sizeof service);
      context[0] = remaining;
      context[1] = cancelled;
      context[2] = status;
      cellHeaderBytes[AUX_PTR / 8] = (uint64_t)(uintptr_t)cellBody;
      charges = fails = exitAt = 0;
      quantum = 0;
      const uint8_t *at = g->code + entry * 16;
      uint64_t result = table[*at]((void *)at, regs, (void *)0x10, (void *)0x20, context, frame);
      uint64_t out[17] = {result, context[0], context[1], context[2], scope[SCOPE_ERROR / 8], exitAt, charges, fails};
      for (int i = 0; i < 8; i++) {
        out[8 + i] = regs[i];
      }
      out[16] = quantum ? (uint64_t)((quantum - g->code) / 16) + 1 : 0;
      for (int i = 0; i < 17; i++) {
        printf("0x%llx%c", (unsigned long long)out[i], i == 16 ? '\n' : ' ');
      }
      if (!g->slice || context[2] != QUANTUM_STATUS) {
        break;
      }
      entry = out[16] - 1;
      remaining = g->slice;
      cancelled = status = 0;
    }
    printf("end\n");
  }
  return 0;
}
]==]

-- Each program run by the shipped interpreter's handlers, as generated C,
-- threaded through a dispatch table whose other entries record the exit.
local function runInterpreted(s, programs, dir)
    local parts, declarations, entries = {'#include "nuppcore.h"'}, {}, {}
    for _, name in ipairs(DERIVED) do
        parts[#parts + 1] = handlergraph.emit(shipped(s, name), "shipped_" .. name)
        declarations[
            #declarations + 1
        ] = "NUPP_HANDLER uint64_t shipped_" .. name .. " (void *, void *, void *, void *, void *, void *);"
        entries[#entries + 1] = ("table[%d] = shipped_%s;"):format(opcode(name), name)
    end
    write(dir .. "/handlers.c", table.concat(parts, "\n"))
    local rows = {
        "typedef struct { uint64_t input[13]; uint64_t slice, entry; uint8_t code[512]; } Program;",
        "static const Program programs[] = {"
    }
    for _, program in ipairs(programs) do
        local input, bytes = {}, {}
        for i, v in ipairs(inputOf(program)) do
            input[i] = ("0x%xULL"):format(v)
        end
        for i = 1, #program.code do
            bytes[i] = tostring(program.code:byte(i))
        end
        rows[
            #rows + 1
        ] = "  {{" .. table.concat(
            input,
            ", "
        ) .. "}, " .. tostring(
            program.slice or 0
        ) .. "ULL, " .. tostring(program.entry or 0) .. "ULL, {" .. table.concat(bytes, ", ") .. "}},"
    end
    rows[#rows + 1] = "};"
    local main = ORACLE:gsub("DECLARATIONS", function()
        return table.concat(
            declarations,
            "\n"
        ) .. (
            "\n#define CELL 0x%xULL\n#define CELL_BODY 0x%xULL\n"
        ):format(
            CELL,
            CELL_BODY
        ) .. (
            "#define SCOPE_ERROR %d\n#define AUX_PTR %d\n#define DISPATCH %d\n#define SERVICE_SCOPE %d\n"
        ):format(
            s.scopeError,
            s.auxPtr,
            s.dispatch,
            s.serviceScope
        ) .. (
            "#define CANCELLED_STATUS %d\n#define QUANTUM_STATUS %d\n#define SLICES %d\n"
        ):format(CANCELLED_STATUS, QUANTUM_STATUS, SLICES)
    end):gsub("PROGRAMS", function()
        return table.concat(rows, "\n")
    end):gsub("TABLE", function()
        return table.concat(entries, "\n    ")
    end)
    write(dir .. "/main.c", main)
    local status, text = shellRun(
        (
            "clang -std=c11 -O1 -w -I%s %s %s -o %s"
        ):format(
            quote(paths.root .. "/native/corec"),
            quote(dir .. "/handlers.c"),
            quote(dir .. "/main.c"),
            quote(dir .. "/oracle")
        )
    )
    test(status == 0, "the interpreter's handlers build: " .. text)
    local status2, output = shellRun(quote(dir .. "/oracle"))
    test(status2 == 0, output)
    local results, rows = {}, {}
    for line in output:gmatch("[^\n]+") do
        if line == "end" then
            results[#results + 1], rows = rows, {}
        else
            local row = {}
            for n in line:gmatch("0x%x+") do
                row[#row + 1] = math.tointeger(tonumber(n))
            end
            rows[#rows + 1] = row
        end
    end

    return results
end

local function arm64()
    local _, machine = shellRun("uname -m")
    return machine:match("arm64") or machine:match("aarch64")
end

H.DERIVED, H.CALLEES, H.FIELDS, H.HALT, H.QUANTUM_STATUS = DERIVED, CALLEES, FIELDS, HALT, QUANTUM_STATUS
H.built, H.opcode, H.encode, H.generate, H.quote = built, opcode, encode, generate, quote
H.runStitched, H.runInterpreted, H.arm64 = runStitched, runInterpreted, arm64

return H
