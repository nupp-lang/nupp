-- Builds a checked guest bundle whose entry, handlers, and cleanup are all
-- selected by the owned x86-64 backend.
local artifact = require("nupp.core.guestartifact")
local guestbuild = require("nupp.core.guestbuild")
local layout = require("nupp.core.guestlayout")
local runtime = require("nupp.core.x64runtime")
local context = require("nupp.runtime.core.context")
local handlers = require("nupp.compiler.pe.handlers")
local nativeos = require("nupp.compiler.vm.nativeos")
local transport = require("nupp.core.transportbundle")
local x64 = require("nupp.compiler.s0.x64")
local code = require("nupp.compiler.s0.x64code")
local entry = require("nupp.compiler.s0.x64entry")

local RAX, RCX, RDX, RSP, RSI, RDI, R8, R9 = 0, 1, 2, 4, 6, 7, 8, 9
local R10, R11, R12, R13, R14, R15 = 10, 11, 12, 13, 14, 15
local JUMP, JE, JNE = "\xe9", "\x0f\x84", "\x0f\x85"
local SCRATCH, WORD = 1048576, 8
local tableSlot, openSlot, symbolSlot = nativeos.foreignImports()

local function load(b, register, base, displacement)
    code.write(b, x64.memory(64, "\x8b", register, base, displacement))
end

local function store(b, register, base, displacement)
    code.write(b, x64.memory(64, "\x89", register, base, displacement))
end

local function address(b, register, base, displacement)
    code.write(b, x64.memory(64, "\x8d", register, base, displacement))
end

local function move(b, dst, src)
    code.write(b, x64.registers(64, "\x8b", dst, src))
end

local function constant(b, register, value)
    code.write(b, x64.moveImmediate(register, value))
end

local function iszero(b, register)
    code.write(b, x64.registers(64, "\x85", register, register))
end

local function rip(b, register, label)
    code.branch(b, x64.modrm(64, "\x8d", 0, register, 5), label)
end

local function jump(b, register)
    code.write(b, x64.registers(32, "\xff", 4, register))
end

local function call(b, symbol, continuation)
    rip(b, R11, continuation)
    store(b, R11, R15, 0)
    code.link(b, JUMP, symbol)
    code.label(b, continuation)
end

-- Kernel calls made by this guest use the process's own exports. Every
-- instance gets its own table from the bridge packet.
local function processSymbol(systemV, symbol, cacheAt)
    local b = code.new()
    local first, second = systemV and RDI or RCX, systemV and RSI or RDX
    local stack = systemV and WORD or 40
    local cached, missing, symbolName = 1, 2, 3

    load(b, R10, R14, tableSlot * WORD)
    load(b, RAX, R10, cacheAt)
    iszero(b, RAX)
    code.branch(b, JNE, cached)
    address(b, RSP, RSP, -stack)
    constant(b, first, 0)
    constant(b, second, 2)
    code.write(b, x64.memory(32, "\xff", 2, R14, openSlot * WORD))
    iszero(b, RAX)
    code.branch(b, JE, missing)

    move(b, first, RAX)
    rip(b, second, symbolName)
    code.write(b, x64.memory(32, "\xff", 2, R14, symbolSlot * WORD))
    iszero(b, RAX)
    code.branch(b, JE, missing)
    load(b, R10, R14, tableSlot * WORD)
    store(b, RAX, R10, cacheAt)
    address(b, RSP, RSP, stack)

    code.label(b, cached)
    code.write(b, "\xc3")
    code.label(b, missing)
    code.write(b, "\x0f\x0b")
    code.label(b, symbolName)
    code.write(b, symbol .. "\0")

    return code.finish(b).bytes
end

local function guestEntry(plan)
    assert(plan.slots == 1 and not plan.mappedStorage and not plan.mappedPool)
    local b = code.new()
    local prepared, opened, started, fillDispatch = 1, 2, 3, 4
    local returned, completed, failed, teardown, closed, finished, done = 5, 6, 7, 8, 9, 10, 11
    local binding, frame = plan.layouts.Binding.offsets, plan.layouts.Frame.offsets
    local descriptor, rootControl = plan.layouts.Descriptor.offsets, plan.layouts.RootControl.offsets
    local saved = plan.contextBytes
    local returnAt, originalAt, scopeAt, resultAt = saved, saved + WORD, saved + 2 * WORD, saved + 3 * WORD
    local extra = 4 * WORD
    local bindingAt, worldAt = plan.bindingOffset + extra, plan.worldOffset + extra
    local storageAt, poolAt = plan.storageOffset + extra, plan.poolOffset + extra
    local dispatchAt, servicesAt = plan.dispatchOffset + extra, plan.servicesOffset + extra
    local arenaAt = plan.spillOffset + extra

    move(b, R13, RSI)
    load(b, R14, RDI, 56)
    load(b, R12, RDI, 40)
    for _, field in ipairs({{24, "data"}, {32, "dataBytes"}, {8, "code"}, {16, "codeBytes"}}) do
        load(b, R10, RDI, field[1])
        store(b, R10, R12, bindingAt + binding[field[2]])
    end
    for _, field in ipairs({
        {"context", 0, context.SIZE},
        {"world", worldAt, plan.layouts.World.size},
        {"storage", storageAt, plan.storageBytes},
        {"pool", poolAt, plan.poolBytes},
        {"helper", arenaAt, SCRATCH - arenaAt}
    }) do
        address(b, R10, R12, field[2])
        store(b, R10, R12, bindingAt + binding[field[1]])
        constant(b, R10, field[3])
        store(b, R10, R12, bindingAt + binding[field[1] .. "Bytes"])
    end

    load(b, R11, R15, 0)
    store(b, R11, R12, returnAt)
    address(b, RDI, R12, servicesAt)
    constant(b, RSI, plan.servicesBytes)
    call(b, "nupp.runtime.core.guestscope.prepareOwned", prepared)
    store(b, RAX, R12, scopeAt)
    iszero(b, RAX)
    code.branch(b, JE, failed)

    move(b, RDI, RAX)
    address(b, RSI, R12, storageAt)
    constant(b, RDX, plan.storageBytes)
    constant(b, RCX, 1)
    constant(b, R8, 0)
    address(b, R9, R12, worldAt)
    constant(b, R10, 0)
    store(b, R10, R15, 2 * WORD)
    store(b, RAX, R15, 3 * WORD)
    call(b, "nupp.runtime.core.guestscope.open", opened)
    code.write(b, "\x48\x83\xf8\x01")
    code.branch(b, JNE, failed)

    address(b, RDI, R12, bindingAt)
    constant(b, RSI, 0)
    call(b, "nupp.runtime.core.guestentry.start", started)
    iszero(b, RAX)
    code.branch(b, JE, failed)
    store(b, RAX, R12, originalAt)
    load(b, R10, R12, scopeAt)
    store(b, R10, R12, context.SERVICE_SCOPE)
    address(b, R8, R12, dispatchAt)
    store(b, R8, R12, context.DISPATCH_TABLE)
    constant(b, R10, -1)
    store(b, R10, R12, context.REMAINING)

    load(b, R11, R12, bindingAt + binding.data)
    load(b, RDX, R11, descriptor.dispatch)
    code.write(b, x64.registers(64, "\x01", RDX, R11))
    load(b, R10, R12, bindingAt + binding.code)
    constant(b, RCX, 256)
    code.label(b, fillDispatch)
    load(b, RDX, R11, 0)
    code.write(b, x64.registers(64, "\x01", R10, RDX))
    store(b, RDX, R8, 0)
    address(b, R11, R11, WORD)
    address(b, R8, R8, WORD)
    code.write(b, x64.registers(64, "\xff", 1, RCX))
    code.branch(b, JNE, fillDispatch)

    load(b, RDI, RAX, frame.code)
    store(b, RDI, R12, context.CODE_START)
    load(b, RSI, RAX, frame.values)
    load(b, RDX, RAX, frame.integers)
    load(b, RCX, RAX, frame.floats)
    move(b, R8, R12)
    move(b, R9, RAX)
    code.write(b, x64.memory(32, "\x0f\xb6", R10, RDI, 0))
    address(b, R11, R12, dispatchAt)
    code.write(b, x64.indexed(64, "\x8b", R11, R11, R10, 3, 0))
    rip(b, R10, returned)
    store(b, R10, R15, 0)
    jump(b, R11)
    code.label(b, returned)

    move(b, RDI, R12)
    load(b, RSI, R12, originalAt)
    load(b, RDX, R12, context.ROOT_SERIAL)
    call(b, "nupp.runtime.core.guestentry.complete", completed)
    code.write(b, "\x48\x83\xf8\x01")
    code.branch(b, JNE, failed)
    load(b, R10, R12, context.STATUS)
    iszero(b, R10)
    code.branch(b, JNE, failed)
    load(b, R10, R12, context.ROOT_CONTROL)
    load(b, R10, R10, rootControl.value)
    store(b, R10, R13, 0)
    constant(b, RAX, 0)
    code.branch(b, JUMP, teardown)

    code.label(b, failed)
    constant(b, RAX, 1)
    code.label(b, teardown)
    store(b, RAX, R12, resultAt)
    load(b, RDI, R12, scopeAt)
    iszero(b, RDI)
    code.branch(b, JE, done)
    move(b, RSI, RDI)
    call(b, "nupp.runtime.core.guestscope.close", closed)
    load(b, RDI, R12, scopeAt)
    call(b, "nupp.runtime.core.guestscope.finish", finished)
    iszero(b, RAX)
    code.branch(b, JNE, done)
    load(b, RAX, R12, resultAt)
    code.label(b, done)
    load(b, R11, R12, returnAt)
    jump(b, R11)

    return arenaAt, code.finish(b)
end

return function(root, target)
    local systemV = target ~= "x86_64-pc-windows-msvc"
    local selected = runtime.select(root, target)
    local program = guestbuild.program("boolean")
    local scopes = selected.artifact.scopes
    local plan = layout.plan({executable = program, scopes = scopes}, SCRATCH, target)
    local arenaAt, wrapper = guestEntry(plan)
    local adapter = entry.packet(systemV, arenaAt)
    local parts, symbols, pending = {wrapper}, {}, {}
    local size = #adapter + #wrapper.bytes
    for index, name in ipairs(selected.names) do
        local body = selected.functions[index]
        local padding = -size % 4
        if padding ~= 0 then
            parts[#parts + 1] = {bytes = string.rep("\x90", padding), calls = {}}
            size = size + padding
        end
        symbols[name] = size
        parts[#parts + 1] = {bytes = body.bytes, calls = body.calls}
        size = size + #body.bytes
        for _, relocation in ipairs(body.calls) do
            pending[relocation.name] = true
        end
    end

    local imports = {}
    for name in pairs(pending) do
        if symbols[name] == nil then
            imports[#imports + 1] = name
        end
    end
    table.sort(imports)
    local cache = 0
    for _, name in ipairs(imports) do
        local slot = tonumber(name:match("^core_os_(%d+)$"))
        local cells = tonumber(name:match("^routine\0cells\0(%d+)$"))
        local symbol = name:match("^foreign\0%d+\0%d+\0%d+\0\0(.+)$")
        local thunk
        if slot then
            assert(slot < tableSlot)
            thunk = x64.memory(32, "\xff", 4, R14, slot * WORD)
        elseif cells then
            assert(cells == tableSlot)
            thunk = x64.memory(64, "\x8b", RAX, R14, cells * WORD) .. "\xc3"
        elseif symbol then
            assert(cache < nativeos.kernelCells())
            thunk = processSymbol(systemV, symbol, cache * WORD)
            cache = cache + 1
        else
            -- This guest does not load named libraries or install callbacks.
            thunk = "\x0f\x0b"
        end
        symbols[name] = size
        parts[#parts + 1] = {bytes = thunk, calls = {}}
        size = size + #thunk
    end

    local chunks, offset = {adapter}, #adapter
    for _, part in ipairs(parts) do
        local encoded = code.place(part, offset, symbols)
        assert(#encoded == #part.bytes)
        chunks[#chunks + 1], offset = encoded, offset + #encoded
    end
    local image = table.concat(chunks)
    local byName = {}
    for _, name in ipairs(guestbuild.dispatchedHandlers()) do
        byName[name] = assert(symbols[handlers.qualified(name)])
    end
    local dispatch = layout.dispatch(byName)
    local data = artifact.encode(program, scopes, dispatch, #image, selected.artifact.raises, target)

    return transport.encode(target, 0, image, data.bytes, SCRATCH, 1)
end
