-- Builds a checked guest bundle whose entry, handlers, and cleanup are all
-- selected by the owned x86-64 backend.
local artifact = require("nupp.core.guestartifact")
local guestbuild = require("nupp.core.guestbuild")
local layout = require("nupp.core.guestlayout")
local runtime = require("nupp.core.ownedruntime")
local context = require("nupp.runtime.core.context")
local handlers = require("nupp.compiler.pe.handlers")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local nativeos = require("nupp.compiler.vm.nativeos")
local transport = require("nupp.core.transportbundle")
local x64 = require("nupp.compiler.backend.x64.encode")
local code = require("nupp.compiler.backend.x64.code")
local entry = require("nupp.compiler.backend.x64.entry")

local RAX, RCX, RDX, RSP, RSI, RDI, R8, R9 = 0, 1, 2, 4, 6, 7, 8, 9
local R10, R11, R12, R13, R14, R15 = 10, 11, 12, 13, 14, 15
local JUMP, JE, JNE = "\xe9", "\x0f\x84", "\x0f\x85"
local SCRATCH, WORD = 1048576, 8
local OPCODES = 256
local ARTIFACT_PATH_BYTES = 4096
local COMPILED_ENTRY = "compiled guest entry"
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

-- Every runtime instance gets its own cache from the bridge packet. A
-- library named relative to the artifact uses the directory the bridge
-- exposed for this entry.
local function foreignSymbol(systemV, symbol, cacheAt, library)
    local b = code.new()
    local first, second = systemV and RDI or RCX, systemV and RSI or RDX
    local home = systemV and 0 or 32
    local relative = library:sub(1, 1) == "@" and library:sub(2):gsub("^/+", "") or nil
    local pathBytes = relative and ARTIFACT_PATH_BYTES or 0
    local stack = home + pathBytes + WORD
    local cached, missing, symbolName, libraryName, directoryName = 1, 2, 3, 4, 5
    local copyRoot, copySuffix, rootDone = 6, 7, 8

    local function foreign(slot)
        code.write(b, x64.memory(32, "\xff", 2, R14, slot * WORD))
        iszero(b, RAX)
        code.branch(b, JE, missing)
    end

    local function open()
        constant(b, second, 2)
        foreign(openSlot)
    end

    local function appendByte()
        code.write(b, x64.memory(8, "\x88", RDX, R11, 0))
        address(b, R10, R10, 1)
        address(b, R11, R11, 1)
    end

    load(b, R10, R14, tableSlot * WORD)
    load(b, RAX, R10, cacheAt)
    iszero(b, RAX)
    code.branch(b, JNE, cached)
    if not systemV and pathBytes > 0 then
        address(b, RSP, RSP, -pathBytes)
        load(b, R10, RSP, 0)
        address(b, RSP, RSP, -home - WORD)
    else
        address(b, RSP, RSP, -stack)
    end
    if relative then
        assert(#relative < pathBytes - 2)
        constant(b, first, 0)
        open()
        move(b, first, RAX)
        rip(b, second, directoryName)
        foreign(symbolSlot)
        load(b, R10, RAX, 0)
        iszero(b, R10)
        code.branch(b, JE, missing)
        address(b, R11, RSP, home)
        constant(b, R8, pathBytes - #relative - 2)
        code.label(b, copyRoot)
        code.write(b, x64.memory(32, "\x0f\xb6", RDX, R10, 0))
        iszero(b, RDX)
        code.branch(b, JE, rootDone)
        iszero(b, R8)
        code.branch(b, JE, missing)
        appendByte()
        code.write(b, x64.registers(64, "\xff", 1, R8))
        code.branch(b, JUMP, copyRoot)
        code.label(b, rootDone)
        constant(b, RDX, 47)
        code.write(b, x64.memory(8, "\x88", RDX, R11, 0))
        address(b, R11, R11, 1)
        rip(b, R10, libraryName)
        code.label(b, copySuffix)
        code.write(b, x64.memory(32, "\x0f\xb6", RDX, R10, 0))
        appendByte()
        iszero(b, RDX)
        code.branch(b, JNE, copySuffix)
        address(b, first, RSP, home)
    elseif library == "" then
        constant(b, first, 0)
    else
        rip(b, first, libraryName)
    end
    open()
    move(b, first, RAX)
    rip(b, second, symbolName)
    foreign(symbolSlot)
    load(b, R10, R14, tableSlot * WORD)
    store(b, RAX, R10, cacheAt)
    address(b, RSP, RSP, stack)

    code.label(b, cached)
    code.write(b, "\xc3")
    code.label(b, missing)
    code.write(b, "\x0f\x0b")
    code.label(b, symbolName)
    code.write(b, symbol .. "\0")
    if library ~= "" then
        code.label(b, libraryName)
        code.write(b, (relative or library) .. "\0")
    end
    if relative then
        code.label(b, directoryName)
        code.write(b, "nupp_core_artifact_directory\0")
    end

    return code.finish(b).bytes
end

local function guestEntry(plan, compiledEntry)
    assert(plan.slots == 1)
    local b = code.new()
    local prepared, opened, started, fillDispatch = 1, 2, 3, 4
    local returned, completed, failed, teardown, closed, finished, done = 5, 6, 7, 8, 9, 10, 11
    local chooseWorker, dispatchHandler, recovered, complete = 12, 13, 14, 15
    local route, interpret = 16, 17
    local observe, dispatchObserved = 18, 19
    local binding, frame = plan.layouts.Binding.offsets, plan.layouts.Frame.offsets
    local descriptor, rootControl = plan.layouts.Descriptor.offsets, plan.layouts.RootControl.offsets
    local saved = plan.contextBytes
    local returnAt, originalAt, scopeAt, resultAt = saved, saved + WORD, saved + 2 * WORD, saved + 3 * WORD
    local workerAt = saved + 4 * WORD
    local originalHandlerAt = saved + 5 * WORD
    local frameAt = saved + 6 * WORD
    local outputAt = saved + 7 * WORD
    local probeAt = saved + 8 * WORD
    local recordExit = compiledEntry and compiledEntry.recordExit
    local extra = (recordExit and 8 + OPCODES or 8) * WORD
    local bindingAt, worldAt = plan.bindingOffset + extra, plan.worldOffset + extra
    local storageAt, poolAt = plan.storageOffset + extra, plan.poolOffset + extra
    local dispatchAt, servicesAt = plan.dispatchOffset + extra, plan.servicesOffset + extra
    local arenaAt = plan.spillOffset + extra

    -- Nupp code keeps R14 and R15 and may overwrite R12, the scratch memory
    -- here, and R13, the output.
    local function restore()
        address(b, R12, R15, -arenaAt)
        load(b, R13, R12, outputAt)
    end

    local function call(symbol, continuation)
        rip(b, R11, continuation)
        store(b, R11, R15, 0)
        code.link(b, JUMP, symbol)
        code.label(b, continuation)
        restore()
    end

    move(b, R13, RSI)
    if compiledEntry then
        constant(b, R10, 0)
        store(b, R10, R13, WORD)
    end
    if recordExit then
        constant(b, R10, -1)
        store(b, R10, R13, 2 * WORD)
    end
    load(b, R14, RDI, 56)
    load(b, R12, RDI, 40)
    store(b, R13, R12, outputAt)
    if plan.workerOrdinal then
        load(b, R10, RDI, 96)
        store(b, R10, R12, workerAt)
    end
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
    call("nupp.runtime.core.guestscope.prepareOwned", prepared)
    store(b, RAX, R12, scopeAt)
    iszero(b, RAX)
    code.branch(b, JE, failed)

    move(b, RDI, RAX)
    if plan.mappedStorage then
        constant(b, RSI, 0)
    else
        address(b, RSI, R12, storageAt)
    end
    constant(b, RDX, plan.storageBytes)
    constant(b, RCX, 1)
    constant(b, R8, plan.mappedPool and plan.firstBytes or 0)
    address(b, R9, R12, worldAt)
    constant(b, R10, 0)
    store(b, R10, R15, 2 * WORD)
    store(b, RAX, R15, 3 * WORD)
    call("nupp.runtime.core.guestscope.open", opened)
    code.write(b, "\x48\x83\xf8\x01")
    code.branch(b, JNE, failed)

    local services = plan.layouts.Services.offsets
    if plan.mappedStorage then
        load(b, R11, R12, scopeAt)
        load(b, R10, R11, services.storage)
        store(b, R10, R12, bindingAt + binding.storage)
    end
    if plan.mappedPool then
        load(b, R11, R12, scopeAt)
        load(b, R10, R11, services.pool)
        store(b, R10, R12, bindingAt + binding.pool)
        load(b, R10, R11, services.poolbytes)
        store(b, R10, R12, bindingAt + binding.poolBytes)
    end
    address(b, RDI, R12, bindingAt)
    constant(b, RSI, plan.lazy and plan.moduleCount - 1 or 0)
    if plan.workerOrdinal then
        load(b, R10, R12, workerAt)
        iszero(b, R10)
        code.branch(b, JE, chooseWorker)
        constant(b, RSI, plan.workerOrdinal)
        code.label(b, chooseWorker)
    end
    call("nupp.runtime.core.guestentry.start", started)
    iszero(b, RAX)
    code.branch(b, JE, failed)
    store(b, RAX, R12, originalAt)
    load(b, R10, R12, scopeAt)
    store(b, R10, R12, context.SERVICE_SCOPE)
    address(b, R8, R12, dispatchAt)
    store(b, R8, R12, context.DISPATCH_TABLE)
    constant(b, R10, -1)
    store(b, R10, R12, context.REMAINING)
    constant(b, R10, 1)
    store(b, R10, R12, context.TEMPLATES)

    load(b, R11, R12, bindingAt + binding.data)
    load(b, RDX, R11, descriptor.dispatch)
    code.write(b, x64.registers(64, "\x01", RDX, R11))
    load(b, R10, R12, bindingAt + binding.code)
    constant(b, RCX, OPCODES)
    if recordExit then
        rip(b, RSI, observe)
        address(b, R9, R12, probeAt)
    end
    code.label(b, fillDispatch)
    load(b, RDX, R11, 0)
    code.write(b, x64.registers(64, "\x01", R10, RDX))
    store(b, RDX, R8, 0)
    address(b, R11, R11, WORD)
    address(b, R8, R8, WORD)
    if recordExit then
        store(b, RSI, R9, 0)
        address(b, R9, R9, WORD)
    end
    code.write(b, x64.registers(64, "\xff", 1, RCX))
    code.branch(b, JNE, fillDispatch)

    if compiledEntry then
        local handlerAt = dispatchAt + compiledEntry.opcode * WORD
        load(b, R10, R12, handlerAt)
        store(b, R10, R12, originalHandlerAt)
        rip(b, R10, route)
        store(b, R10, R12, handlerAt)
    end

    load(b, RDI, RAX, frame.code)
    store(b, RDI, R12, context.CODE_START)
    move(b, R9, RAX)
    code.label(b, dispatchHandler)
    load(b, RSI, R9, frame.values)
    load(b, RDX, R9, frame.integers)
    load(b, RCX, R9, frame.floats)
    move(b, R8, R12)
    code.write(b, x64.memory(32, "\x0f\xb6", R10, RDI, 0))
    address(b, R11, R12, dispatchAt)
    code.write(b, x64.indexed(64, "\x8b", R11, R11, R10, 3, 0))
    rip(b, R10, returned)
    store(b, R10, R15, 0)
    jump(b, R11)
    code.label(b, returned)
    restore()
    move(b, RDI, R12)
    load(b, RSI, R12, scopeAt)
    call("nupp.runtime.core.guestuncaught.recover", recovered)
    iszero(b, RAX)
    code.branch(b, JE, complete)
    move(b, RDI, RAX)
    load(b, R9, R12, context.STATE)
    load(b, R9, R9, plan.layouts.State.offsets.active)
    code.branch(b, JUMP, dispatchHandler)

    code.label(b, complete)
    move(b, RDI, R12)
    load(b, RSI, R12, originalAt)
    load(b, RDX, R12, context.ROOT_SERIAL)
    call("nupp.runtime.core.guestentry.complete", completed)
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
    call("nupp.runtime.core.guestscope.close", closed)
    load(b, RDI, R12, scopeAt)
    call("nupp.runtime.core.guestscope.finish", finished)
    iszero(b, RAX)
    code.branch(b, JNE, done)
    load(b, RAX, R12, resultAt)
    code.label(b, done)
    load(b, R11, R12, returnAt)
    jump(b, R11)

    if compiledEntry then
        -- A handler's fifth argument is the context, which the scratch memory
        -- starts with.
        code.label(b, route)
        move(b, R12, R8)
        load(b, R10, R9, frame.functionId)
        constant(b, R11, compiledEntry.owner)
        code.write(b, x64.registers(64, "\x3b", R10, R11))
        code.branch(b, JNE, interpret)
        load(b, R10, R9, frame.code)
        code.write(b, x64.registers(64, "\x3b", R10, RDI))
        code.branch(b, JNE, interpret)
        -- A recovery can redispatch the same instruction. Restore its
        -- interpreted handler before entering the compiled function.
        load(b, R11, R12, originalHandlerAt)
        store(b, R11, R12, dispatchAt + compiledEntry.opcode * WORD)
        if recordExit then
            store(b, R9, R12, frameAt)
            address(b, R11, R12, probeAt)
            store(b, R11, R12, context.DISPATCH_TABLE)
        end
        load(b, R13, R12, outputAt)
        constant(b, R10, 1)
        store(b, R10, R13, WORD)
        code.link(b, JUMP, COMPILED_ENTRY)
        code.label(b, interpret)
        load(b, R11, R12, originalHandlerAt)
        jump(b, R11)
    end

    if recordExit then
        -- Observe only the first dispatch out of compiled code. A dispatch
        -- into its caller keeps the sentinel written at entry.
        code.label(b, observe)
        move(b, R12, R8)
        address(b, R11, R12, dispatchAt)
        store(b, R11, R12, context.DISPATCH_TABLE)
        load(b, R10, R12, frameAt)
        code.write(b, x64.registers(64, "\x3b", R9, R10))
        code.branch(b, JNE, dispatchObserved)
        load(b, R10, R9, frame.code)
        move(b, R11, RDI)
        code.write(b, x64.registers(64, "\x2b", R11, R10))
        load(b, R13, R12, outputAt)
        store(b, R11, R13, 2 * WORD)
        code.label(b, dispatchObserved)
        code.write(b, x64.memory(32, "\x0f\xb6", R10, RDI, 0))
        address(b, R11, R12, dispatchAt)
        code.write(b, x64.indexed(64, "\x8b", R11, R11, R10, 3, 0))
        jump(b, R11)
    end

    return arenaAt, code.finish(b)
end

local function bundle(selected, program, target, compiledEntry)
    local systemV = target ~= "x86_64-pc-windows-msvc"
    local scopes = selected.artifact.scopes
    local plan = layout.plan({executable = program, scopes = scopes}, SCRATCH, target)
    if compiledEntry then
        local body = assert(program.functions[compiledEntry.owner + 1])
        assert(body.owner == compiledEntry.owner and body.instructionCount > 0)
        compiledEntry = {
            owner = body.owner,
            opcode = assert(body.code:byte(1)),
            code = compiledEntry.code,
            recordExit = compiledEntry.recordExit
        }
    end
    local arenaAt, wrapper = guestEntry(plan, compiledEntry)
    local adapter = entry.packet(systemV, arenaAt)
    local parts, symbols, pending = {wrapper}, {}, {}
    local size = #adapter + #wrapper.bytes

    local function append(name, body)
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

    for index, name in ipairs(selected.names) do
        append(name, selected.functions[index])
    end
    if compiledEntry then
        append(COMPILED_ENTRY, compiledEntry.code)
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
        local library, symbol = name:match("^foreign\0%d+\0%d+\0%d+\0([^\0]*)\0(.+)$")
        local thunk
        if slot then
            assert(slot < tableSlot)
            thunk = x64.memory(32, "\xff", 4, R14, slot * WORD)
        elseif cells then
            assert(cells == tableSlot)
            thunk = x64.memory(64, "\x8b", RAX, R14, cells * WORD) .. "\xc3"
        elseif symbol then
            assert(cache < nativeos.kernelCells())
            thunk = foreignSymbol(systemV, symbol, cache * WORD, library)
            cache = cache + 1
        else
            -- The checked fixtures do not install libffi collection callbacks.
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
    for name, id in pairs(corebytecode.typedIds()) do
        dispatch[id + 1] = assert(symbols[handlers.qualified((name:gsub("%.", "_")))], name)
    end
    local data = artifact.encode(program, scopes, dispatch, #image, selected.artifact.raises, target)
    local abi = target == "x86_64-apple-darwin" and "x86_64-unknown-linux-gnu" or target
    if compiledEntry then
        return transport.encode(abi, 0, image, data.bytes, SCRATCH, compiledEntry.recordExit and 3 or 2)
    end

    local selectedByName, internalSymbols, heights = {}, {}, {}
    for index, name in ipairs(selected.names) do
        selectedByName[name] = selected.functions[index]
        internalSymbols[name] = symbols[name]
    end

    local function height(name)
        if heights[name] ~= nil then
            return heights[name] or nil
        end
        local body = selectedByName[name]
        local frame, extent = body.frameBytes, body.frameBytes
        heights[name] = false
        for _, call in ipairs(body.calls) do
            if selectedByName[call.name] then
                local child = height(call.name)
                if not child then
                    return nil
                end
                extent = math.max(extent, child + (call.held and frame or 0))
            end
        end
        heights[name] = extent

        return extent
    end

    for _, name in ipairs(selected.names) do
        height(name)
    end

    return transport.encode(
        abi,
        0,
        image,
        data.bytes,
        SCRATCH,
        1
    ), {symbols = internalSymbols, heights = heights, dispatch = dispatch, extent = SCRATCH - arenaAt}
end

-- A suite selects the same checked runtime for several programs. Only the
-- runtime depends solely on the checkout and target. Each program still gets
-- its own bytecode, symbols and entry wrapper.
local lastRoot, lastTarget, lastSelection

return function(root, target, caseName)
    if root ~= lastRoot or target ~= lastTarget then
        lastSelection = runtime.select(root, target)
        lastRoot, lastTarget = root, target
    end
    local selected = lastSelection
    local program = guestbuild.program(caseName or "boolean")

    return {
        executable = program,
        scopes = selected.artifact.scopes,
        emit = function(compiledEntry)
            return bundle(selected, program, target, compiledEntry)
        end
    }
end
