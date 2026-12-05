-- Baseline stitching: per-opcode code templates, lowered through the owned
-- backend from the handlers the step function derives, are copied and patched
-- into one handler-ABI function per program. The stitched function runs
-- through the bridge's bundle loader and agrees with the shipped interpreter's
-- handlers, run as generated C, on every generated program.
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
local M = {}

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
    "r7"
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
local ANSWER, CHARGES, FAILS, EXIT, CELLVALUE = VARS, VARS + 8, VARS + 16, VARS + 24, VARS + 32
local SPILL, SCRATCH = 0x10000, 0x100000
local INPUT_WORDS = 13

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
    emit(arm.ldr(8, 9, 20, 24))
    emit(arm.str(8, 9, 19, ANSWER))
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
    local entryAdr = emit(0)
    addOffset(w, 1, 19, FRAME + 32)
    emit(arm.movz(64, 2, 0x10, 0))
    emit(arm.movz(64, 3, 0x20, 0))
    addOffset(w, 4, 19, CTX)
    addOffset(w, 5, 19, FRAME)
    local call = emit(0)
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
    -- guestops.charge(ctx, frame, pc, scope): counted, answering the input's word.
    symbols["nupp.runtime.core.guestops.charge"] = #w * 4
    emit(arm.ldr(8, 9, 19, CHARGES))
    emit(arm.add_imm(64, 9, 9, 1, 0))
    emit(arm.str(8, 9, 19, CHARGES))
    emit(arm.ldr(8, 0, 19, ANSWER))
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
    w[haltAdr] = arm.adr(10, halt - (haltAdr - 1) * 4)
    w[bytecodeAdr] = arm.adr(9, bytecodeAt - (bytecodeAdr - 1) * 4)
    w[entryAdr] = arm.adr(0, bytecodeAt - (entryAdr - 1) * 4)
    w[call] = arm.bl(codeAt + stitched.entry * 4 - (call - 1) * 4)
    local bytes = {}
    for i, word in ipairs(w) do
        bytes[i] = string.char(word & 255, (word >> 8) & 255, (word >> 16) & 255, (word >> 24) & 255)
    end

    return transport.encode("aarch64", 0, table.concat(bytes) .. code, string.rep("\0", 8), SCRATCH, #FIELDS)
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

local function inputOf(program)
    local values = {program.remaining, program.cancelled, program.status, 0, CELL}
    for i = 1, 8 do
        values[#values + 1] = program.regs[i]
    end
    assert(#values == INPUT_WORDS)

    return values
end

-- Each program run on the bridge from its first instruction, stitched whole.
local function runStitched(s, programs, dir)
    local tool = bridge()
    local results = {}
    for p, program in ipairs(programs) do
        local last = #program.code // 16 - 1
        local stitched = stitcher.stitch(s.handles, program.code, 0, last, s.dispatch)
        local path = dir .. "/p" .. p
        write(path .. ".bundle", bundle(s, stitched, program.code))
        write(path .. ".in", words(inputOf(program)))
        local status, text = shellRun(
            ("%s %s %s %s"):format(quote(tool), quote(path .. ".bundle"), quote(path .. ".in"), quote(path .. ".out"))
        )
        test(status == 0, "program " .. p .. " on the bridge: " .. text)
        results[p] = unwords(source(path .. ".out"))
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
static uint8_t context[256];
static uint64_t scope[16];
static uint64_t cellHeaderBytes[4];
static uint64_t cellBody[1] = {CELL_BODY};
static uint64_t chargeAnswer, charges, fails, exitAt;
static const uint8_t *codeBase;

uint64_t guestops_charge (void *ctx, void *frame, void *pc, void *s) {
  (void)ctx; (void)frame; (void)pc; (void)s;
  charges++;
  return chargeAnswer;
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
    memset(context, 0, sizeof context);
    memset(scope, 0, sizeof scope);
    nupp_handler *pointer = table;
    void *service = scope;
    memcpy(context + DISPATCH, &pointer, sizeof pointer);
    memcpy(context + SERVICE_SCOPE, &service, sizeof service);
    memcpy(context + 0, &g->input[0], 8);
    memcpy(context + 8, &g->input[1], 8);
    memcpy(context + 16, &g->input[2], 8);
    chargeAnswer = g->input[3];
    cellHeaderBytes[AUX_PTR / 8] = (uint64_t)(uintptr_t)cellBody;
    charges = fails = exitAt = 0;
    uint64_t *regs = frame + 4;
    for (int i = 0; i < 8; i++) {
      regs[i] = g->input[5 + i];
    }
    codeBase = g->code;
    uint64_t result = table[g->code[0]]((void *)g->code, regs, (void *)0x10, (void *)0x20, context, frame);
    uint64_t out[16] = {result, 0, 0, 0, scope[SCOPE_ERROR / 8], exitAt, charges, fails};
    memcpy(&out[1], context + 0, 8);
    memcpy(&out[2], context + 8, 8);
    memcpy(&out[3], context + 16, 8);
    for (int i = 0; i < 8; i++) {
      out[8 + i] = regs[i];
    }
    for (int i = 0; i < 16; i++) {
      printf("0x%llx%c", (unsigned long long)out[i], i == 15 ? '\n' : ' ');
    }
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
        "typedef struct { uint64_t input[13]; uint8_t code[512]; } Program;",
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
        rows[#rows + 1] = "  {{" .. table.concat(input, ", ") .. "}, {" .. table.concat(bytes, ", ") .. "}},"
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
        ):format(s.scopeError, s.auxPtr, s.dispatch, s.serviceScope)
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
    local results = {}
    for line in output:gmatch("[^\n]+") do
        local row = {}
        for n in line:gmatch("0x%x+") do
            row[#row + 1] = math.tointeger(tonumber(n))
        end
        results[#results + 1] = row
    end

    return results
end

local function arm64()
    local _, machine = shellRun("uname -m")
    return machine:match("arm64") or machine:match("aarch64")
end

function M.templatesHaveTheirHoles()
    local s = built()
    for _, name in ipairs(DERIVED) do
        local t = s.templates[opcode(name)]
        test(#t.words > 0, name)
        local used = {}
        for _, site in ipairs(t.sites) do
            used[site.operand] = true
        end
        for k in ipairs(t.operands) do
            test(used[k], name .. " operand " .. k .. " has a hole")
        end
    end
    test.eq(#s.templates[opcode("Move")].continuations, 1)
    test.eq(#s.templates[opcode("JmpIf")].continuations, 2)
    test.eq(#s.templates[opcode("JmpIf")].calls, 1)
    test.eq(#s.templates[opcode("GetCell")].calls, 2)
end

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copy(v)
    end

    return out
end

local function refused(t, expect, reason)
    local ok, err = pcall(loader.loadCode, t, expect)
    test(not ok, reason .. ": the template loaded")
    test(tostring(err):find(reason, 1, true) ~= nil, "refused for " .. tostring(err) .. ", not " .. reason)
end

function M.theLoaderRefusesTemplatesTheStitcherCouldNotFill()
    local s = built()
    local code = opcode("JmpIf")
    local expect = {opcode = code, callees = CALLEES}
    local t = s.templates[code]
    refused(t, {opcode = opcode("Move"), callees = CALLEES}, "code template of another opcode")
    refused(t, {opcode = code, callees = {}}, "a call of a function the loader does not bind")
    local site = copy(t)
    site.words[site.sites[1].word + 2] = site.words[site.sites[1].word + 2] ~ (1 << 5)
    refused(site, expect, "a site that is not its operand's hole")
    local moved = copy(t)
    moved.sites[1].operand = #moved.operands + 1
    refused(moved, expect, "a site of no operand")
    local wide = copy(t)
    wide.operands[1].offset = 16
    refused(wide, expect, "operand outside its instruction")
    local continuation = copy(t)
    continuation.words[continuation.continuations[1].word] = arm.ret(30)
    refused(continuation, expect, "a continuation that is not its branch")
    local away = copy(t)
    away.words[#away.words + 1] = arm.b(-4 * (#away.words + 1))
    refused(away, expect, "a branch out of the template")
    local indirect = copy(t)
    indirect.words[#indirect.words + 1] = arm.br(9)
    refused(indirect, expect, "an indirect branch that is not a hole")
    local relative = copy(t)
    relative.words[#relative.words + 1] = arm.adr(9, 0)
    refused(relative, expect, "a read relative to the code")
    local stray = copy(t)
    stray.words[#stray.words + 1] = arm.movk(64, 9, codetemplate.OPERAND[4], 3)
    refused(stray, expect, "an operand marker outside its hole")
    local ok = pcall(stitcher.stitch, {[code] = t}, string.rep("\0", 16), 0, 0, s.dispatch)
    test(not ok, "the stitcher takes only published templates")
end

function M.stitchedCodeLeavesOnlyThroughItsExits()
    local s = built()
    local program = encode({
        {op = opcode("Not"), a = 1, b = 0},
        {op = opcode("JmpIfNot"), a = 1, d = -2},
        {op = opcode("Move"), a = 2, b = 1},
        {op = HALT}
    })
    local stitched = stitcher.stitch(s.handles, program, 0, 3, s.dispatch)
    test.eq(stitched.entry, 0)
    test.eq(#stitched.exits, 1, "the one instruction no template covers")
    test.eq(stitched.exits[1].index, 3)
    local branches = 0
    for at, word in ipairs(stitched.words) do
        if word == codetemplate.BR_X16 then
            branches = branches + 1
            test(at == stitched.exits[1].word + 4, "an indirect branch outside the exit")
        end
    end
    test.eq(branches, 1)
end

function M.stitchedProgramsAgreeWithInterpretation()
    if not arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local s = built()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    local programs = generate(7, 120)
    local interpreted = runInterpreted(s, programs, dir)
    local stitched = runStitched(s, programs, dir)
    test.eq(#interpreted, #programs)
    for p = 1, #programs do
        for f, field in ipairs(FIELDS) do
            test.eq(stitched[p][f], interpreted[p][f], ("program %d %s"):format(p, field))
        end
    end
    os.execute("rm -rf " .. quote(dir))
end

return M
