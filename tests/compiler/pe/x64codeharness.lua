-- The x86-64 entry and runtime stand-ins for codeharness.lua.
local x64 = require("nupp.compiler.backend.x64.encode")
local code = require("nupp.compiler.backend.x64.code")
local entry = require("nupp.compiler.backend.x64.entry")

local RAX, RCX, RDX, RSI, RDI, R8, R9, R10, R11, R13, R14, R15 = 0, 1, 2, 6, 7, 8, 9, 10, 11, 13, 14, 15
local JUMP, JE, JNE = "\xe9", "\x0f\x84", "\x0f\x85"
local CHARGE = "nupp.runtime.core.guestops.charge"
local FAIL = "nupp.runtime.core.guestops.fail"
local CELL_HEADER = "nupp.runtime.core.guestops.cellHeader"
local BACK_EDGE = "nupp.runtime.core.tiering.backEdge"

return function(s, layout, ops, emittedHandlers, program, compiled, enteredAt, stopOpcode, systemV, measure)
    local b = code.new()
    local serial = 0
    -- How many bytes come before each label.
    local offsetOf = {}

    local function new()
        serial = serial + 1
        return serial
    end

    local function emit(bytes)
        code.write(b, bytes)
    end

    local function here(label)
        code.label(b, label)
        offsetOf[label] = b.size
    end

    local function branch(op, label)
        code.branch(b, op, label)
    end

    local function rip(reg, label)
        branch(x64.modrm(64, "\x8d", 0, reg, 5), label)
    end

    local function load(reg, base, offset)
        emit(x64.memory(64, "\x8b", reg, base, offset))
    end

    local function store(reg, base, offset)
        emit(x64.memory(64, "\x89", reg, base, offset))
    end

    local function address(reg, base, offset)
        emit(x64.memory(64, "\x8d", reg, base, offset))
    end

    local function move(dst, src)
        emit(x64.registers(64, "\x8b", dst, src))
    end

    local function test(reg)
        emit(x64.registers(64, "\x85", reg, reg))
    end

    local function bin(op, dst, src)
        emit(x64.registers(64, op, dst, src))
    end

    local function inc(reg)
        emit(x64.registers(64, "\xff", 0, reg))
    end

    local function shr(reg, bits)
        emit(x64.registers(64, "\xc1", 5, reg) .. string.char(bits))
    end

    local function shl(reg, bits)
        emit(x64.registers(64, "\xc1", 4, reg) .. string.char(bits))
    end

    local function constant(reg, value)
        emit(x64.moveImmediate(reg, value))
    end

    local function memoryConst(value, offset)
        constant(R10, value)
        store(R10, R14, offset)
    end

    local function resume()
        emit(x64.memory(32, "\xff", 4, R15, 0))
    end

    local function jump(reg)
        emit(x64.registers(32, "\xff", 4, reg))
    end

    local function ticks()
        -- LFENCE; RDTSC; LFENCE. Combine the high and low halves in RAX.
        emit("\x0f\xae\xe8\x0f\x31\x0f\xae\xe8")
        shl(RDX, 32)
        bin("\x0b", RAX, RDX)
    end

    local halt, bytecode, tableAt, base, returned, compiledAt = new(), new(), new(), new(), new(), new()
    local handlerLabels = {}
    local ctx, scope = layout.ctx, layout.scope
    local symbols = {}
    local adapter = entry.packet(systemV, layout.spill)
    -- All code labels are relative to the end of the packet adapter.
    here(base)
    -- Nupp code keeps R14 and R15 and may overwrite every other register, so R14
    -- holds the scratch memory, which the stand-ins below read too.
    load(R14, RDI, 40)
    store(RSI, R14, layout.output)
    load(R13, RDI, 72) -- input
    load(R10, R15, 0) -- adapter's return address
    store(R10, R14, layout.returned)
    rip(R10, returned)
    store(R10, R15, 0)

    address(R10, R14, layout.data)
    store(R10, R14, ctx + layout.dataPointer)
    constant(R11, layout.dataWord)
    move(RAX, R11)
    constant(RCX, layout.dataWords)
    local initData = new()
    here(initData)
    store(RAX, R10, 0)
    bin("\x03", RAX, R11)
    address(R10, R10, 8)
    emit(x64.registers(64, "\xff", 1, RCX))
    branch(JNE, initData)

    for i = 0, 2 do
        load(R10, R13, i * 8)
        store(R10, R14, ctx + i * 8)
    end
    address(R10, R14, layout.dispatch)
    store(R10, R14, ctx + s.dispatch)
    address(R11, R14, scope)
    store(R11, R14, ctx + s.serviceScope)
    rip(R11, halt)
    for op = 0, 255 do
        store(R11, R10, op * 8)
    end
    for _, op in ipairs(ops) do
        handlerLabels[op] = new()
        rip(R11, op == stopOpcode and halt or handlerLabels[op])
        store(R11, R10, op * 8)
    end

    address(R10, R14, layout.body)
    store(R10, R14, layout.header + s.auxPtr)
    memoryConst(layout.cellBody, layout.body)
    constant(R10, s.kindCell)
    emit(x64.memory(8, "\x88", R10, R14, layout.header + s.kind))
    constant(R11, layout.cell)
    constant(R10, layout.tagObject)
    address(RAX, R14, layout.header)
    bin("\x0b", RAX, R10)
    store(RAX, R14, layout.cellValue)
    for i = 0, 7 do
        load(R10, R13, (5 + i) * 8)
        bin("\x3b", R10, R11)
        bin("\x0f\x44", R10, RAX)
        store(R10, R14, layout.frame + 32 + i * 8)
    end

    load(R10, R13, 24)
    rip(R11, tableAt)
    emit(x64.indexed(64, "\x8b", R11, R11, R10, 3, 0))
    rip(RAX, base)
    bin("\x03", R11, RAX)
    rip(RDI, bytecode)
    shl(R10, 4)
    bin("\x03", RDI, R10)
    address(RSI, R14, layout.frame + 32)
    if measure then
        ticks()
        store(RAX, R14, layout.ticks)
    end
    constant(RDX, 0x10)
    constant(RCX, 0x20)
    address(R8, R14, ctx)
    address(R9, R14, layout.frame)
    jump(R11)

    here(returned)
    load(R13, R14, layout.output)
    store(RAX, R13, 0)
    if measure then
        ticks()
        load(R10, R14, layout.ticks)
        bin("\x2b", RAX, R10)
        store(RAX, R13, 17 * 8)
    end
    for i, offset in ipairs({
        ctx,
        ctx + 8,
        ctx + 16,
        scope + s.scopeError,
        layout.exit,
        layout.charges,
        layout.fails
    }) do
        load(R10, R14, offset)
        store(R10, R13, i * 8)
    end
    constant(R11, layout.cell)
    load(RAX, R14, layout.cellValue)
    for i = 0, 7 do
        load(R10, R14, layout.frame + 32 + i * 8)
        bin("\x3b", R10, RAX)
        bin("\x0f\x44", R10, R11)
        store(R10, R13, (8 + i) * 8)
    end
    load(R10, R14, layout.quantum)
    test(R10)
    local notParked = new()
    branch(JE, notParked)
    rip(R11, bytecode)
    bin("\x2b", R10, R11)
    shr(R10, 4)
    inc(R10)
    here(notParked)
    store(R10, R13, 16 * 8)
    constant(RAX, 0)
    load(R10, R14, layout.returned)
    jump(R10)

    -- Runtime stand-ins use the same internal continuation as handlers.
    symbols[CHARGE] = b.size
    load(R10, R14, layout.charges)
    inc(R10)
    store(R10, R14, layout.charges)
    load(R10, RDI, 16)
    test(R10)
    local ready, budget, stop = new(), new(), new()
    branch(JNE, stop)
    load(R10, RDI, 8)
    test(R10)
    branch(JE, budget)
    constant(R10, layout.cancelledStatus)
    store(R10, RCX, s.scopeError)
    branch(JUMP, stop)
    here(budget)
    load(R10, RDI, 0)
    test(R10)
    branch(JNE, ready)
    constant(R10, layout.quantumStatus)
    store(R10, RDI, 16)
    store(RDX, R14, layout.quantum)
    here(stop)
    constant(RAX, 0)
    resume()
    here(ready)
    constant(RAX, 1)
    resume()

    symbols[FAIL] = b.size
    load(R10, R14, layout.fails)
    inc(R10)
    store(R10, R14, layout.fails)
    store(RCX, R8, s.scopeError)
    resume()

    symbols[CELL_HEADER] = b.size
    load(R10, R14, layout.cellValue)
    address(R11, R14, layout.header)
    constant(RAX, 0)
    bin("\x3b", RDI, R10)
    bin("\x0f\x44", RAX, R11)
    resume()

    symbols[BACK_EDGE] = b.size
    for name in pairs(layout.extraCallees) do
        symbols[name] = b.size
    end
    constant(RAX, 0)
    resume()

    here(halt)
    rip(R10, bytecode)
    move(R11, RDI)
    bin("\x2b", R11, R10)
    shr(R11, 4)
    inc(R11)
    store(R11, R14, layout.exit)
    constant(RAX, 7)
    resume()

    local function put(body)
        emit(code.place(body, b.size, symbols))
    end

    if compiled then
        here(compiledAt)
        put(compiled)
    end
    for _, op in ipairs(ops) do
        here(handlerLabels[op])
        put(emittedHandlers[op])
    end
    here(bytecode)
    emit(program)
    here(tableAt)
    for i = 0, #program // 16 - 1 do
        local op = program:byte(i * 16 + 1)
        local label = compiled and i == enteredAt and compiledAt or handlerLabels[op] or halt
        emit(x64.littleEndian(offsetOf[label], 8))
    end

    local offsets = {}
    for name, offset in pairs(symbols) do
        offsets[name] = #adapter + offset
    end

    return adapter .. code.finish(
        b
    ).bytes, {symbols = offsets, entry = compiled and #adapter + offsetOf[compiledAt], halt = #adapter + offsetOf[halt]}
end
