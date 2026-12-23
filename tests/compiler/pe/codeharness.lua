-- The bridge and interpreter harness the compiled-code tests share: the
-- derived handler graphs, generated programs, a bundle running a program
-- through the bridge's bundle loader, and the shipped interpreter's handlers
-- run as the generated C they had (shippedhandlers.lua) over the same
-- programs. In the bundle the interpreter is the derived handlers through
-- the owned backend (`graphstage.emit`), reached through the context's
-- dispatch table, and compiled code is entered at one instruction and
-- leaves to them. Both sides call the same stand-ins for the runtime
-- operations the handlers call, and both run a program in slices when it
-- has one: each run after the first resumes where the charge parked the
-- task, with the window it left.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local bridge = require("helpers.corebridge")
local service = require("nupp.compiler.vm.nativeservice")
local guestbuild = require("nupp.core.guestbuild")
local transport = require("nupp.core.transportbundle")
local targetlayout = require("nupp.compiler.targetlayout")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local arm = require("nupp.compiler.s0.arm64")
local coreform = require("nupp.compiler.pe.coreform")
local handlers = require("nupp.compiler.pe.handlers")
local graphstage = require("nupp.compiler.pe.graphstage")

local regex = require("regex")
local EXITPATTERN = regex.compile([=[__exit__:([0-9]+)[[:space:]]*$]=])
local EXITPATTERN2 = regex.compile([=[__exit__:[0-9]+[[:space:]]*$]=])
local MODULEPATTERN = regex.compile([[([A-Za-z0-9_]+)\.([A-Za-z0-9_]+)$]])
local LINEPATTERN = regex.compile([[[^\n\r]+]])
local NPATTERN = regex.compile([[0x[A-Fa-f0-9]+]])
local ARMPATTERN = regex.compile([[arm64]])
local AARCHPATTERN = regex.compile([[aarch64]])
local PINPATTERN = regex.compile([[\nBACKEND_CLANG_VERSION=([0-9.]+)\n]])
local FOUNDPATTERN = regex.compile([=[(?s)^[[:space:]]*(.*?)[[:space:]]*$]=])
local H = {}

local DERIVED = {"Move", "Nil", "Not", "JmpIf", "JmpIfNot", "GetCell"}
local graphc = dofile(paths.tests .. "/compiler/pe/graphc.lua")
local SHIPPED = dofile(paths.tests .. "/compiler/pe/shippedhandlers.lua")
local SOURCE = paths.root .. "/src/"
local LINUX_X64, WINDOWS_X64 = "x86_64-unknown-linux-gnu", "x86_64-pc-windows-msvc"

local function x64Host()
    local host = targetlayout.hostKey()
    return (host == LINUX_X64 or host == WINDOWS_X64) and host or nil
end

local env = environment.new(paths.root, {cache = false, config = {include = {"src"}}})
local CELL = 0xfffc000000004000
local CELL_BODY = 0x1234
local TAG_OBJ = 0x7ffd000000000000
local UNLIMITED = -1
local CALLEES = {
    ["nupp.runtime.core.guestops.charge"] = true,
    ["nupp.runtime.core.guestops.fail"] = true,
    ["nupp.runtime.core.guestops.cellHeader"] = true,
    -- Tier-up's counter, which Jmp, JmpIf and JmpIfNot call only where the
    -- context carries templates: never here.
    ["nupp.runtime.core.tiering.backEdge"] = true
}
-- What a suite adds to the six derived opcodes: `callees`, by name, which
-- answer zero in both runs, and `opcodes`, each a {name, code} whose handler
-- graph is in the build's `graphs` and whose generated C the interpreter
-- runs.
local EXTRA = {callees = {}, opcodes = {}}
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
    return SOURCE .. name:replace(".", "/") .. ".nupp"
end

local function opcode(name)
    return corebytecode.describe(name).id
end

local state

-- The step function, the runtime's service closure and the derived graphs:
-- one build's work, shared by every test here. A `handler`
-- fixture ({moduleName, path, include}) joins the build with its `step` a
-- handler root.
local function built(handler)
    if state then
        assert(state.handler == handler, "one build per suite")
        return state
    end
    local fixtures, roots, handlerRoots = guestbuild.runtimeUnits(paths.root, false)
    if handler then
        fixtures[#fixtures + 1] = handler
        roots[#roots + 1] = {handler.moduleName, "step"}
        handlerRoots[handler.moduleName .. ".step"] = true
    end
    local build = service.buildUnits(fixtures, roots, handlerRoots)
    local closure = service.closure(build.catalog)
    -- The step function's core form, from the tree the runtime's session
    -- checked, so its derived handlers are issued as graphs of it.
    local m = coreform.desugar(build.session.tree(handlers.STEP_MODULE).root, modulePath(handlers.STEP_MODULE))
    local constants = {}
    for _, name in ipairs(m.requires) do
        local ok, tree = pcall(build.session.tree, name)
        if ok then
            constants[name] = coreform.exportedConstants(tree.root)
        end
    end
    local graphs = {}
    for _, name in ipairs(DERIVED) do
        local code = opcode(name)
        graphs[code] = handlers.derive(m, code, build).graph
    end
    local heap = build.session.module("nupp.runtime.vm.heap").checkedExports.types.Header
    local context = constants["nupp.runtime.core.context"]
    state = {
        handler = handler,
        x64 = x64Host(),
        build = build,
        step = m,
        constants = constants,
        graphs = graphs,
        -- The code of each handler graph the interpreter has run.
        emitted = {},
        dispatch = context.DISPATCH_TABLE.value,
        templates = context.TEMPLATES.value,
        serviceScope = context.SERVICE_SCOPE.value,
        scopeError = closure.layout.offsets.error,
        auxPtr = assert(targetlayout.of(heap, "aarch64-apple-darwin")).offsets.auxPtr,
        -- What makes the one cell a cell to the runtime itself.
        kind = assert(targetlayout.of(heap, "aarch64-apple-darwin")).offsets.kind,
        kindCell = 6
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
            ins.c or 0,
            d & 255,
            (d >> 8) & 255,
            (d >> 16) & 255,
            d >> 24
        ) .. string.rep("\0", 8)
    end

    return table.concat(parts)
end

local HALT = 0 -- K: an opcode with no handler here, so a program ends at it.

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

-- Runs `command`, or stops it and everything it started after
-- `LIMIT_SECONDS`: generated code that is wrong may never finish.
local LIMIT_SECONDS = tonumber(os.getenv("NUPP_PE_LIMIT")) or 600
local LIMITED = "perl -e '$p = fork; if (!$p) { setpgrp(0, 0); exec \"/bin/sh\", \"-c\", $ARGV[1] } "
    .. "$SIG{ALRM} = sub { kill -9, $p; print \"stopped after $ARGV[0] seconds\\n\"; exit 124 }; "
    .. "alarm $ARGV[0]; waitpid $p, 0; exit($? >> 8)' "

local function shellRun(command)
    command = LIMITED .. LIMIT_SECONDS .. " '" .. command:replace("'", "'\\''") .. "'"
    local pipe = assert(io.popen(command .. " 2>&1; echo __exit__:$?"))
    local output = pipe:read("a")
    pipe:close()

    return tonumber(EXITPATTERN:find(output)?.:get(1)), (EXITPATTERN2:replace(output, ""))
end

local function quote(value)
    return "'" .. tostring(value):replace("'", "'\\''") .. "'"
end

-- Scratch layout of a bridge run.
local CTX, TABLE, SCOPE, FRAME, HEADER, BODY, VARS = 0x1000, 0x2000, 0x3000, 0x4000, 0x5000, 0x5800, 0x6000
local QUANTUM, CHARGES, FAILS, EXIT, CELLVALUE, TICKS = VARS, VARS + 8, VARS + 16, VARS + 24, VARS + 32, VARS + 40
-- An entering run's integer window, the stack pointer it calls with, and how
-- far below it the exit handler ran.
local INTS, CALL_SP, DEPTH = VARS + 48, VARS + 56, VARS + 64
-- `isb`, and `mrs` of the virtual counter and its frequency, register zero.
local ISB, MRS_CNTVCT, MRS_CNTFRQ = 0xd5033fdf, 0xd53be040, 0xd53be000
local SPILL, SCRATCH = 0x10000, 0x100000
-- An array a suite's handler may read: DATA_WORDS words, word i holding
-- (i + 1) * DATA_WORD, so that a sum which kept only half of each shows.
-- Its address is the context's word at DATA_POINTER, past what the runtime
-- keeps there.
local DATA, DATA_WORDS, DATA_WORD, DATA_POINTER = 0x8000, 4096, 0x100000001, 240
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

-- What `graphstage.emit` is asked for here.
local function target(s, name)
    return {
        machine = s.x64 and graphstage.X86_64 or graphstage.MACHINE,
        windows = s.x64 == WINDOWS_X64,
        dispatch = s.dispatch,
        name = name
    }
end

-- The interpreter of a bundle: the code of each handler graph of `s`, by
-- opcode, emitted once.
local function interpreter(s)
    local ops, codes = {}, {}
    for op in pairs(s.graphs) do
        ops[#ops + 1] = op
    end
    table.sort(ops)
    for _, op in ipairs(ops) do
        local g = s.graphs[op]
        s.emitted[g] = s.emitted[g] or graphstage.emit(g, target(s, "handler_" .. op))
        codes[op] = s.emitted[g]
    end

    return ops, codes
end

-- Instructions `program.code` from instruction `program.entry` (the first
-- when absent) compiled by the graph stage and the owned backend, with
-- `options` of `graphstage.compose`: the code, its graph and the pass
-- manager's report in it. Nil when the entry instruction has no handler
-- graph: there the interpreter runs.
local function compiled(s, program, options, phases)
    local entry = program.entry or 0
    if not s.graphs[program.code:byte(entry * 16 + 1)] then
        return nil
    end
    -- Compiled code counts no back edges: its function is compiled already.
    local destination = target(s, "compiled")
    local with = {check = true, entry = entry, context = {[s.templates] = 0}, machine = destination.machine}
    for k, v in pairs(options or {}) do
        with[k] = v
    end
    local started = os.clock()
    local g, report = graphstage.compose(s.graphs, program.code, 0, #program.code // 16 - 1, with)
    if phases then
        phases.compose = (phases.compose or 0) + os.clock() - started
    end
    local code = graphstage.emit(g, destination, phases)
    code.graph, code.report = g, report

    return code
end

-- The code running `code`'s instructions once: a C-boundary entry (x0 a
-- bundle packet, x1 the output) that lays out the frame, context, dispatch
-- table and service scope in the packet's scratch, the runtime operations
-- the handlers call, an exit handler, the interpreter's handlers, which
-- the dispatch table holds by opcode with the exit handler for every other
-- opcode, and the instructions. It reaches all of it relative to itself, so
-- it runs wherever it is put.
--
-- A run starts at the instruction its input names, in that instruction's
-- handler. With `entered` ({code, entry}), `code` is what `compiled`
-- answered for instruction `entry`, and a run that starts there starts in
-- it: compiled code is entered at that one instruction and leaves to the
-- interpreter through the dispatch table.
-- With `stopOpcode`, dispatch to that opcode records the frame before its
-- interpreter handler runs.
--
-- With `enter`, the words of a handler that enters the code at the address in
-- its integer window's first word (native.enter), the entry calls that
-- handler with the starting code's address there instead of calling the code,
-- and the output's word after the counter's frequency is how far the exit
-- handler's stack pointer is below the entry's call: zero when the handler
-- entered the code without a native frame of its own.
local function image(s, entered, code, enter, stopOpcode)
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
    -- The array, and where the context names it.
    addOffset(w, 9, 19, DATA)
    emit(arm.str(8, 9, 19, CTX + DATA_POINTER))
    constant(w, 11, DATA_WORD)
    emit(arm.add_imm(64, 12, 11, 0, 0))
    emit(arm.movz(64, 10, DATA_WORDS, 0))
    emit(arm.str(8, 12, 9, 0))
    emit(arm.add_reg(64, 12, 12, 11, 0))
    emit(arm.add_imm(64, 9, 9, 8, 0))
    emit(arm.sub_imm(64, 10, 10, 1, 0))
    emit(arm.cbnz(64, 10, -4 * 4))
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
    local ops, codes = interpreter(s)
    local handlerAdr = {}
    for _, op in ipairs(ops) do
        handlerAdr[op] = emit(0)
        emit(arm.str(8, 10, 9, op * 8))
    end
    -- The cell every GetCell may read.
    addOffset(w, 9, 19, BODY)
    emit(arm.str(8, 9, 19, HEADER + s.auxPtr))
    constant(w, 9, CELL_BODY)
    emit(arm.str(8, 9, 19, BODY))
    emit(arm.movz(64, 9, s.kindCell, 0))
    addOffset(w, 10, 19, HEADER)
    emit(arm.str(1, 9, 10, s.kind))
    -- A program names the cell CELL; what runs holds the tagged address of
    -- its header, as the runtime would.
    constant(w, 11, CELL)
    constant(w, 12, TAG_OBJ)
    addOffset(w, 9, 19, HEADER)
    emit(arm.orr_reg(64, 12, 12, 9))
    emit(arm.str(8, 12, 19, CELLVALUE))
    -- The window.
    for i = 0, 7 do
        emit(arm.ldr(8, 9, 20, (5 + i) * 8))
        emit(arm.cmp_reg(64, 9, 11))
        emit(arm.csel(64, 9, 12, 9, 0))
        emit(arm.str(8, 9, 19, FRAME + 32 + i * 8))
    end
    -- The instruction the run starts at, input word 3, and where it starts.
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
    local enterAdr
    if enter then
        emit(arm.str(8, 12, 19, INTS))
        addOffset(w, 2, 19, INTS)
        emit(arm.add_imm(64, 9, 31, 0, 0))
        emit(arm.str(8, 9, 19, CALL_SP))
        enterAdr = emit(0)
    end
    -- The counter before and after, isb ordering each read (`mrs xN,
    -- cntvct_el0`), and its frequency.
    emit(ISB)
    emit(MRS_CNTVCT | 9)
    emit(arm.str(8, 9, 19, TICKS))
    emit(arm.blr(12))
    emit(ISB)
    emit(MRS_CNTVCT | 9)
    emit(arm.ldr(8, 10, 19, TICKS))
    emit(arm.sub_reg(64, 9, 9, 10, 0))
    emit(arm.str(8, 9, 19, TICKS))
    -- Outputs, in FIELDS order.
    emit(arm.ldr(8, 16, 31, 160))
    emit(arm.str(8, 0, 16, 0))
    for at, offset in ipairs({CTX + 0, CTX + 8, CTX + 16, SCOPE + s.scopeError, EXIT, CHARGES, FAILS}) do
        emit(arm.ldr(8, 9, 19, offset))
        emit(arm.str(8, 9, 16, at * 8))
    end
    constant(w, 11, CELL)
    emit(arm.ldr(8, 12, 19, CELLVALUE))
    for i = 0, 7 do
        emit(arm.ldr(8, 9, 19, FRAME + 32 + i * 8))
        emit(arm.cmp_reg(64, 9, 12))
        emit(arm.csel(64, 9, 11, 9, 0))
        emit(arm.str(8, 9, 16, (8 + i) * 8))
    end
    emit(arm.ldr(8, 9, 19, TICKS))
    emit(arm.str(8, 9, 16, #FIELDS * 8))
    emit(MRS_CNTFRQ | 9)
    emit(arm.str(8, 9, 16, (#FIELDS + 1) * 8))
    if enter then
        emit(arm.ldr(8, 9, 19, DEPTH))
        emit(arm.str(8, 9, 16, (#FIELDS + 2) * 8))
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
    -- The runtime operations the handlers call.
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
    -- tiering.backEdge(ctx, frame, pc, scope): no code to enter.
    symbols["nupp.runtime.core.tiering.backEdge"] = #w * 4
    emit(arm.movz(64, 0, 0, 0))
    emit(arm.ret(30))
    -- A suite's extra callees: zero.
    local zero = #w * 4
    emit(arm.movz(64, 0, 0, 0))
    emit(arm.ret(30))
    for name in pairs(EXTRA.callees) do
        symbols[name] = zero
    end
    -- The exit handler: records one past the instruction it was given.
    local halt = #w * 4
    if enter then
        emit(arm.ldr(8, 10, 19, CALL_SP))
        emit(arm.add_imm(64, 11, 31, 0, 0))
        emit(arm.sub_reg(64, 10, 10, 11, 0))
        emit(arm.str(8, 10, 19, DEPTH))
    end
    local bytecodeAdr = emit(0)
    emit(arm.sub_reg(64, 9, 0, 9, 0))
    emit(arm.ubfm(64, 9, 9, 4, 63))
    emit(arm.add_imm(64, 9, 9, 1, 0))
    emit(arm.str(8, 9, 19, EXIT))
    emit(arm.movz(64, 0, 7, 0))
    emit(arm.ret(30))
    if enter then
        w[enterAdr] = arm.adr(12, #w * 4 - (enterAdr - 1) * 4)
        for _, word in ipairs(enter) do
            emit(word)
        end
    end
    while #w % 4 ~= 0 do
        emit(arm.brk(0))
    end

    -- Code `graphstage.emit` answered, placed here: where it is.
    local function put(emitted)
        local at = #w * 4
        local placed = graphstage.place(emitted, at, symbols)
        assert(#placed == #emitted.words, "a callee out of reach inside one image")
        for _, word in ipairs(placed) do
            emit(word)
        end

        return at
    end

    local compiledAt = entered and put(entered.code)
    local handlerAt = {}
    for _, op in ipairs(ops) do
        handlerAt[op] = put(codes[op])
        local target = op == stopOpcode and halt or handlerAt[op]
        w[handlerAdr[op]] = arm.adr(10, target - (handlerAdr[op] - 1) * 4)
    end
    while #w % 4 ~= 0 do
        emit(arm.brk(0))
    end
    local bytecodeAt = #w * 4
    -- After the instructions, where a run that starts at each one starts:
    -- the compiled code, the instruction's handler, or the exit handler.
    local count = #code // 16
    local tableAt = bytecodeAt + #code
    local entries = {}
    for i = 0, count - 1 do
        local offset = handlerAt[code:byte(i * 16 + 1)] or halt
        if entered and i == entered.entry then
            offset = compiledAt
        end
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

    return table.concat(bytes) .. code .. table.concat(entries)
end

local x64Image

local function imageX64(s, entered, instructions, stopOpcode, measure)
    x64Image = x64Image or dofile(paths.tests .. "/compiler/pe/x64codeharness.lua")
    local ops, codes = interpreter(s)
    local layout = {
        ctx = CTX,
        dispatch = TABLE,
        scope = SCOPE,
        frame = FRAME,
        header = HEADER,
        body = BODY,
        spill = SPILL,
        returned = VARS + 72,
        exit = EXIT,
        charges = CHARGES,
        fails = FAILS,
        quantum = QUANTUM,
        cellValue = CELLVALUE,
        ticks = TICKS,
        cell = CELL,
        cellBody = CELL_BODY,
        tagObject = TAG_OBJ,
        data = DATA,
        dataWord = DATA_WORD,
        dataWords = DATA_WORDS,
        dataPointer = DATA_POINTER,
        quantumStatus = QUANTUM_STATUS,
        cancelledStatus = CANCELLED_STATUS,
        extraCallees = EXTRA.callees
    }

    return x64Image(
        s,
        layout,
        ops,
        codes,
        instructions,
        entered and entered.code,
        entered and entered.entry,
        stopOpcode,
        s.x64 == LINUX_X64,
        measure
    )
end

-- That code as a bundle the bridge's loader runs.
local function bundle(s, entered, code, enter, stopOpcode, measure)
    local outputs = #FIELDS + (enter and 3 or 2)
    if s.x64 then
        assert(enter == nil, "x64 graph harness entry uses its own convention")
        local made = imageX64(s, entered, code, stopOpcode, measure)
        return transport.encode(s.x64, 0, made, string.rep("\0", 8), SCRATCH, outputs)
    end
    local made = image(s, entered, code, enter, stopOpcode)

    return transport.encode("aarch64", 0, made, string.rep("\0", 8), SCRATCH, outputs)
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

-- Each program run on the bridge from its entry instruction (its first
-- when it names none), by the interpreter. With `make`, a run starts in the
-- code `make` answers for the program and the instruction the run starts
-- at, `compiled`'s or nil for the interpreter, and that code leaves to the
-- interpreter. A program with a `slice` runs again, from where the charge
-- parked it with the window it left, on a fresh slice, until it does not
-- park: the answer is one row per run.
local function runCompiled(s, programs, dir, make, measure)
    local tool = bridge()
    local results = {}
    for p, program in ipairs(programs) do
        local path = dir .. "/p" .. p
        local rows, entry, regs, run = {}, program.entry or 0, program.regs, program
        local bundles = {}
        for _ = 1, SLICES do
            if not bundles[entry] then
                local code = make and make(program, entry)
                bundles[entry] = path .. "." .. entry .. ".bundle"
                write(
                    bundles[entry],
                    bundle(s, code and {code = code, entry = entry}, program.code, nil, program.stopOpcode, measure)
                )
            end
            write(path .. ".in", words(inputOf(run, entry, regs)))
            local status, text = shellRun(
                ("%s %s %s %s"):format(quote(tool), quote(bundles[entry]), quote(path .. ".in"), quote(path .. ".out"))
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

local ORACLE = [==[
#include <stdio.h>
#include <string.h>
#include "nuppcore.h"

DECLARATIONS
static uint64_t context[32];
static uint64_t scope[16];
static uint64_t cellHeaderBytes[4];
static uint64_t cellValue;
static uint64_t cellBody[1] = {CELL_BODY};
static uint64_t dataWords[DATA_WORDS];
static uint64_t charges, fails, exitAt;
static const uint8_t *quantum;
static const uint8_t *codeBase;

STUBS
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
  return value == cellValue ? (uint64_t)(uintptr_t)cellHeaderBytes : 0;
}

uint64_t tiering_backEdge (void *ctx, void *frame, void *pc, void *s) {
  (void)ctx; (void)frame; (void)pc; (void)s;
  return 0;
}

#if defined(__aarch64__) || defined(_M_ARM64)
static inline uint64_t ticks (void) {
  uint64_t t;
  __asm__ volatile("isb\n\tmrs %0, cntvct_el0" : "=r"(t));
  return t;
}

static inline uint64_t frequency (void) {
  uint64_t f;
  __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(f));
  return f;
}
#elif defined(__x86_64__) || defined(_M_X64)
static inline uint64_t ticks (void) {
  uint32_t low, high;
  __asm__ volatile("lfence\n\trdtsc\n\tlfence" : "=a"(low), "=d"(high) : : "memory");
  return ((uint64_t)high << 32) | low;
}

static inline uint64_t frequency (void) {
  return 1; /* Report reference ticks directly. */
}
#else
static inline uint64_t ticks (void) {
  return 0;
}

static inline uint64_t frequency (void) {
  return 1;
}
#endif

static NUPP_HANDLER uint64_t recorder (void *pc, void *regs, void *ints, void *floats, void *ctx, void *frame) {
  (void)regs; (void)ints; (void)floats; (void)ctx; (void)frame;
  exitAt = (uint64_t)(((const uint8_t *)pc - codeBase) / 16) + 1;
  return 7;
}

PROGRAMS

int main (void) {
  static nupp_handler table[256];
  static uint64_t frame[4 + 8];
  for (uint64_t i = 0; i < DATA_WORDS; i++) {
    dataWords[i] = (i + 1) * DATA_WORD;
  }
  for (unsigned p = 0; p < sizeof programs / sizeof programs[0]; p++) {
    const Program *g = &programs[p];
    for (int i = 0; i < 256; i++) {
      table[i] = recorder;
    }
    setups[p](table);
    uint64_t *regs = frame + 4;
    /* A program names the cell CELL; what runs holds the tagged address of
       its header, as the runtime would. */
    cellValue = TAG_OBJ | (uint64_t)(uintptr_t)cellHeaderBytes;
    ((uint8_t *)cellHeaderBytes)[KIND] = KIND_CELL;
    for (int i = 0; i < 8; i++) {
      regs[i] = g->input[5 + i] == CELL ? cellValue : g->input[5 + i];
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
      context[DATA_POINTER / 8] = (uint64_t)(uintptr_t)dataWords;
      cellHeaderBytes[AUX_PTR / 8] = (uint64_t)(uintptr_t)cellBody;
      charges = fails = exitAt = 0;
      quantum = 0;
      const uint8_t *at = g->code + entry * 16;
      uint64_t before = ticks();
      uint64_t result = table[*at]((void *)at, regs, (void *)0x10, (void *)0x20, context, frame);
      uint64_t elapsed = ticks() - before;
      uint64_t out[19] = {result, context[0], context[1], context[2], scope[SCOPE_ERROR / 8], exitAt, charges, fails};
      for (int i = 0; i < 8; i++) {
        out[8 + i] = regs[i] == cellValue ? CELL : regs[i];
      }
      out[16] = quantum ? (uint64_t)((quantum - g->code) / 16) + 1 : 0;
      out[17] = elapsed;
      out[18] = frequency();
      for (int i = 0; i < 19; i++) {
        printf("0x%llx%c", (unsigned long long)out[i], i == 18 ? '\n' : ' ');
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

-- Derived handler graph `g` with each instruction read replaced by what the
-- instruction at byte `at` of `code` holds there: that instruction's handler,
-- specialized, as generated C would compile it. The rest of the graph is
-- shared with `g`, so its declarations keep their identity.
local function specialized(g, code, at)
    local defs = {}
    for _, b in ipairs(g.blocks) do
        for i, v in ipairs(b.dst) do
            if v ~= 0 then
                defs[v] = {b, i}
            end
        end
    end
    local out = {}
    for k, v in pairs(g) do
        out[k] = v
    end
    out.blocks = {}
    for bi, b in ipairs(g.blocks) do
        local copy = {}
        for k, v in pairs(b) do
            copy[k] = v
        end
        copy.op, copy.args = {}, {}
        for i, op in ipairs(b.op) do
            copy.op[i], copy.args[i] = op, b.args[i]
            if op == "ProgramLoad" then
                local d = assert(defs[b.args[i][2]], "an instruction read at an unknown offset")
                local offset = math.tointeger(tonumber(d[1].args[d[2]][1]))
                local access = b.args[i][3]
                local value = 0
                for byte = access.width - 1, 0, -1 do
                    value = value << 8 | code:byte(at + offset + byte + 1)
                end
                local bits = access.width * 8
                if (access.kind == "int32" or access.signed == true) and bits < 64 and value >= 1 << (bits - 1) then
                    value = value - (1 << bits)
                end
                copy.op[i], copy.args[i] = "NativeConstant", {tostring(value)}
            end
        end
        out.blocks[bi] = copy
    end

    return out
end

-- Each program run by the shipped interpreter's handlers, as the generated C
-- they had when the derived ones replaced them (shippedhandlers.lua), threaded
-- through a dispatch table whose other entries record the exit.
-- With `perInstruction`, each instruction instead runs its own derived
-- handler specialized to it, dispatched by the instruction's number in
-- place of its opcode.
-- With `perInstruction` a function, it answers one handler graph for the
-- whole program (or nil), which runs as instruction 0's handler: generated C
-- for a program compiled as one function.
local function runInterpreted(s, programs, dir, perInstruction, compiler)
    local whole = type(perInstruction) == "function" and perInstruction
    local parts, declarations, setups = {'#include "nuppcore.h"'}, {}, {}

    local function declare(name)
        declarations[
            #declarations + 1
        ] = "NUPP_HANDLER uint64_t " .. name .. " (void *, void *, void *, void *, void *, void *);"
    end

    local shippedEntries = {}
    for _, name in ipairs(DERIVED) do
        if not perInstruction then
            parts[#parts + 1] = SHIPPED[name].c
            declare("shipped_" .. name)
        end
        shippedEntries[#shippedEntries + 1] = ("table[%d] = shipped_%s;"):format(opcode(name), name)
    end
    for _, extra in ipairs(EXTRA.opcodes) do
        if not perInstruction then
            parts[#parts + 1] = graphc.emit(s.graphs[extra.code], "derived_" .. extra.name)
            declare("derived_" .. extra.name)
        end
        shippedEntries[#shippedEntries + 1] = ("table[%d] = derived_%s;"):format(extra.code, extra.name)
    end
    local codes = {}
    for p, program in ipairs(programs) do
        local entries, code = {}, program.code
        if perInstruction then
            local bytes = {}
            for i = 0, #code // 16 - 1 do
                local op = code:byte(i * 16 + 1)
                bytes[#bytes + 1] = string.char(i) .. code:sub(i * 16 + 2, i * 16 + 16)
                local composed = whole and i == 0 and whole(program)
                if composed then
                    local name = ("whole_%d"):format(p)
                    parts[#parts + 1] = graphc.emit(composed, name)
                    declare(name)
                    entries[#entries + 1] = ("table[0] = %s;"):format(name)
                elseif not whole and s.graphs[op] then
                    local name = ("ins_%d_%d"):format(p, i)
                    parts[#parts + 1] = graphc.emit(specialized(s.graphs[op], code, i * 16), name)
                    declare(name)
                    entries[#entries + 1] = ("table[%d] = %s;"):format(i, name)
                end
            end
            code = table.concat(bytes)
        else
            entries = shippedEntries
        end
        codes[p] = code
        setups[
            #setups + 1
        ] = ("static void setup_%d (nupp_handler *table) {\n  %s\n}"):format(p, table.concat(entries, "\n  "))
    end
    write(dir .. "/handlers.c", table.concat(parts, "\n"))
    local rows = {
        "typedef struct { uint64_t input[13]; uint64_t slice, entry; uint8_t code[512]; } Program;",
        "static const Program programs[] = {"
    }
    for p, program in ipairs(programs) do
        local input, bytes = {}, {}
        for i, v in ipairs(inputOf(program)) do
            input[i] = ("0x%xULL"):format(v)
        end
        for i = 1, #codes[p] do
            bytes[i] = tostring(codes[p]:byte(i))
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
    rows[#rows + 1] = table.concat(setups, "\n")
    local names = {}
    for p = 1, #programs do
        names[p] = "setup_" .. p
    end
    rows[#rows + 1] = "static void (*const setups[])(nupp_handler *) = {" .. table.concat(names, ", ") .. "};"
    local main = ORACLE:gsub("DECLARATIONS", function()
        return table.concat(
            declarations,
            "\n"
        ) .. (
            "\n#define CELL 0x%xULL\n#define CELL_BODY 0x%xULL\n#define TAG_OBJ 0x%xULL\n#define KIND %d\n#define KIND_CELL %d\n"
        ):format(
            CELL,
            CELL_BODY,
            TAG_OBJ,
            s.kind,
            s.kindCell
        ) .. (
            "#define SCOPE_ERROR %d\n#define AUX_PTR %d\n#define DISPATCH %d\n#define SERVICE_SCOPE %d\n"
        ):format(
            s.scopeError,
            s.auxPtr,
            s.dispatch,
            s.serviceScope
        ) .. (
            "#define CANCELLED_STATUS %d\n#define QUANTUM_STATUS %d\n#define SLICES %d\n"
        ):format(
            CANCELLED_STATUS,
            QUANTUM_STATUS,
            SLICES
        ) .. (
            "#define DATA_WORDS %d\n#define DATA_WORD 0x%xULL\n#define DATA_POINTER %d\n"
        ):format(DATA_WORDS, DATA_WORD, DATA_POINTER)
    end):gsub("STUBS", function()
        local stubs = {}
        for name in pairs(EXTRA.callees) do
            local modulematch = MODULEPATTERN:find(name)
            local module, fn = modulematch?.:get(1), modulematch?.:get(2)
            stubs[#stubs + 1] = ("uint64_t %s_%s (void) { return 0; }"):format(module, fn)
        end
        table.sort(stubs)

        return table.concat(stubs, "\n")
    end):gsub("PROGRAMS", function()
        return table.concat(rows, "\n")
    end)
    write(dir .. "/main.c", main)
    local host = targetlayout.hostKey() or ""
    local executable = dir .. (host:has("-windows-") and "/oracle.exe" or "/oracle")
    local mathLibrary = host:has("-linux-") and " -lm" or ""
    local status, text = shellRun(
        (
            "%s -std=c11 -O2 -w -I%s %s %s%s -o %s"
        ):format(
            quote(compiler or "clang"),
            quote(paths.root .. "/native/corec"),
            quote(dir .. "/handlers.c"),
            quote(dir .. "/main.c"),
            mathLibrary,
            quote(executable)
        )
    )
    test(status == 0, "the interpreter's handlers build: " .. text)
    local status2, output = shellRun(quote(executable))
    test(status2 == 0, output)
    local results, rows = {}, {}
    for linematch in LINEPATTERN:each(output) do
        local line = linematch.text
        if line == "end" then
            results[#results + 1], rows = rows, {}
        else
            local row = {}
            for nmatch in NPATTERN:each(line) do
                local n = nmatch.text
                row[#row + 1] = math.tointeger(tonumber(n))
            end
            rows[#rows + 1] = row
        end
    end

    return results
end

local function arm64()
    local _, machine = shellRun("uname -m")
    return ARMPATTERN:find(machine)?.text or AARCHPATTERN:find(machine)?.text
end

function H.comparisonClang(run)
    run = run or shellRun
    local pin = assert(PINPATTERN:find((source(paths.root .. "/scripts/toolchain.pins")))?.:get(1))
    local found, path = run("command -v clang")
    test(found == 0, "the backend comparison requires Clang " .. pin .. " on PATH")
    path = FOUNDPATTERN:find(path)?.:get(1)
    local status, output = run(quote(path) .. " --version")
    local banner = LINEPATTERN:find(output)?.text or ""
    local version = banner:match("%f[%a]clang version (%S+)")
    test(status == 0 and version == pin, "the backend comparison requires Clang " .. pin .. ", found " .. banner)

    return path, banner
end

H.EXTRA = EXTRA
H.renderGraph = graphc.emit
H.DERIVED, H.CALLEES, H.FIELDS, H.HALT, H.QUANTUM_STATUS = DERIVED, CALLEES, FIELDS, HALT, QUANTUM_STATUS
H.built, H.opcode, H.encode, H.generate, H.quote = built, opcode, encode, generate, quote
H.runCompiled, H.runInterpreted = runCompiled, runInterpreted
H.arm64, H.x64Host = arm64, x64Host
function H.supported()
    return x64Host() ~= nil or arm64()
end

H.compiled, H.target, H.imageX64 = compiled, target, imageX64
H.image, H.bundle, H.inputOf, H.words, H.unwords, H.bridge = image, bundle, inputOf, words, unwords, bridge
H.shellRun, H.write, H.source, H.SCRATCH = shellRun, write, source, SCRATCH
H.DATA_WORDS, H.DATA_WORD, H.DATA_POINTER = DATA_WORDS, DATA_WORD, DATA_POINTER

return H
