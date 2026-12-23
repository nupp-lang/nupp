-- Stages the suite's Nupp program for run.lua: builds bench/compare/workloads.nupp
-- as a bundle with the tier-up kit, the way tests/compiler/pe/petieruptest.lua
-- builds its programs, and writes it, the kit and libffi to a directory.
--
--   nupp run bench/compare/stage.lua STAGE_DIR
--
-- Prints the bridge to run the bundle with. The construction below is petieruptest's
-- (derived, height, program); it is copied rather than shared so this harness changes
-- no test file. shortcut: a copy of petieruptest's staging, share it when that test
-- moves it into a helper.
local fs = require("nupp.compiler.fs")
local sharedcache = require("nupp.core.sharedcache")
local guestbuild = require("nupp.core.guestbuild")
local shim = require("nupp.core.guestshim")
local writer = require("nupp.core.guestartifact")
local transport = require("nupp.core.transportbundle")
local service = require("nupp.compiler.vm.nativeservice")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local selector = require("nupp.compiler.s0.select")
local coreform = require("nupp.compiler.pe.coreform")
local units = require("nupp.compiler.pe.units")
local handlers = require("nupp.compiler.pe.handlers")
local graphstage = require("nupp.compiler.pe.graphstage")
local background = require("nupp.compiler.pe.background")
local metadata = require("nupp.compiler.vm.metadata")
local targetlayout = require("nupp.compiler.targetlayout")

local paths = {root = assert(os.getenv("PWD"), "run from the repository root")}

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function write(path, bytes)
    local file = assert(io.open(path, "wb"))
    file:write(bytes)
    file:close()
end

local function read(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local bytes = file:read("a")
    file:close()

    return bytes
end

local function shellRun(command)
    local pipe = assert(io.popen(command .. " 2>&1; echo status=$?"))
    local text = pipe:read("a")
    pipe:close()
    local status = tonumber(text:match("status=(%d+)%s*$"))

    return status, (text:gsub("status=%d+%s*$", ""))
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

local SCRATCH = 1048576
-- The opcodes a compiled loop holds. Every other instruction is an exit to
-- the interpreter.
local COMPILED = {
    "K",
    "Move",
    "Nil",
    "Not",
    "Add",
    "Sub",
    "Mul",
    "Mod",
    "Lt",
    "Le",
    "Eq",
    "Jmp",
    "JmpIf",
    "JmpIfNot",
    "GetCell",
    -- What a loop that calls functions holds besides: the calls, the returns,
    -- and what its callees read of their closures.
    "CallK",
    "Ret",
    "RetN",
    "GetUpval",
    "SetCell",
    "LibCall"
}
local BRANCHES = {"Jmp", "JmpIf", "JmpIfNot"}
-- The runtime modules, and the one function, whose leaf graphs are inlined
-- into the handlers that call them.
local INLINED = {
    ["nupp.runtime.core.guestarith"] = true,
    ["nupp.runtime.core.coreintegers"] = true,
    ["nupp.runtime.core.guestops.cellHeader"] = true,
    -- Which library calls run in replay is a question of the call's id,
    -- which a compiled instruction knows.
    ["nupp.runtime.core.guesttables.replays"] = true
}

local function opcode(name)
    return corebytecode.describe(name).id
end

local function calleeOf(declaration)
    return tostring(declaration.moduleName) .. "." .. tostring(declaration.name)
end

-- Each call `visit` is given of the calls native graph `g` makes: the
-- callee's declaration.
local function eachCall(g, visit)
    for _, b in ipairs(g.blocks) do
        for at, op in ipairs(b.op) do
            if op == "NativeLeafCall" or op == "NativeHelperCall" then
                visit(b.args[at][1])
            end
        end
    end
end

local runtime

-- The runtime's unit session, the handler graph of each compiled opcode
-- with its helpers inlined, and what each function those graphs call can do
-- to memory: one build's work, shared by the tests here.
local function derived()
    if runtime then
        return runtime
    end
    local fixtures, roots, handlerRoots = guestbuild.runtimeUnits(paths.root, false)
    local build = service.buildUnits(fixtures, roots, handlerRoots)
    local path = paths.root .. "/src/" .. handlers.STEP_MODULE:gsub("%.", "/") .. ".nupp"
    local step = coreform.desugar(build.session.tree(handlers.STEP_MODULE).root, path)
    local made = {}

    -- The graph of `declaration`'s unit, or nil where the evaluator refuses the
    -- unit, whose calls are left calls. Any other error is raised.
    local function leaf(declaration)
        local key = calleeOf(declaration)
        if made[key] == nil then
            local module = build.session.module(declaration.moduleName)
            local owner = module.exports[declaration.name] or module.functions[declaration.name]
            local ok, g = pcall(units.graph, owner, service.options(build.catalog, owner), nativegraph)
            if not ok and not tostring(g):find("^unit " .. key:gsub("%p", "%%%0") .. " is not built: ") then
                error(g, 0)
            end
            made[key] = ok and g or false
        end

        return made[key] or nil
    end

    local function resolve(declaration)
        if INLINED[declaration.moduleName] or INLINED[calleeOf(declaration)] then
            return leaf(declaration)
        end

        return nil
    end

    local graphs, effects = {}, {}
    for _, name in ipairs(COMPILED) do
        local code = opcode(name)
        local g = graphstage.inline(handlers.derive(step, code, build).graph, resolve)
        graphs[code] = g
        eachCall(g, function(declaration)
            local key = calleeOf(declaration)
            if effects[key] == nil then
                local callee = leaf(declaration)
                effects[key] = callee and graphstage.summarize(callee) or false
            end
        end)
    end

    local function constants(module)
        return coreform.exportedConstants(build.session.tree(module).root)
    end

    -- The byte `field` of struct `name` in `module` starts at on this host.
    local function offset(module, name, field)
        for _, block in ipairs(build.session.tree(module).root.blocks) do
            for _, item in ipairs(block.stats) do
                local declaration = item.kind == "exportStmt" and item.stat or item
                if declaration.name and declaration.name.text == name then
                    local layout = metadata.structLayout(declaration, targetlayout.hostKey())
                    assert(layout.supported, "no layout of " .. name .. ": " .. tostring(layout.error))
                    for _, member in ipairs(layout.fields) do
                        if member.name == field then
                            return member.offset
                        end
                    end
                end
            end
        end
        error("no field " .. name .. "." .. field .. " in " .. module, 0)
    end

    -- Where the call cache is (nupp.runtime.core.guestops.prepare), as the
    -- kit's `calls` names it for tier-up's compiler.
    local context = constants("nupp.runtime.core.context")
    local scope, ops = constants("nupp.runtime.core.guestscope"), constants("nupp.runtime.core.guestops")
    runtime = {
        graphs = graphs,
        effects = effects,
        context = context,
        tiering = constants("nupp.runtime.core.tiering"),
        calls = {
            scope = context.SERVICE_SCOPE.value,
            entries = offset("nupp.runtime.core.guestscope", "Services", "calls"),
            slots = scope.CALL_SLOTS.value,
            bytes = scope.CALL_BYTES.value,
            shift = ops.INSTRUCTION_SHIFT.value,
            pc = ops.CALL_PC.value,
            info = ops.CALL_INFO.value,
            code = offset("nupp.runtime.core.frames", "FunctionInfo", "code"),
            count = offset("nupp.runtime.core.frames", "FunctionInfo", "instructionCount"),
            id = offset("nupp.runtime.core.frames", "FunctionInfo", "id"),
            functionId = offset("nupp.runtime.core.frames", "Frame", "functionId"),
            -- Where the catalog keeps each function's info, for a call the
            -- cache has lost.
            catalog = context.CATALOG.value,
            functions = offset("nupp.runtime.core.guestcatalog", "Catalog", "count"),
            infos = offset("nupp.runtime.core.guestcatalog", "Catalog", "infos"),
            infoBytes = offset("nupp.runtime.core.frames", "FunctionInfo", "rootDescriptor") + 8,
            opcodes = {[opcode("CallK")] = true}
        }
    }

    return runtime
end

-- How far below the context's arena base `code` and what it calls spill, as
-- the link measures a call chain (nupp.core.link), or nil for a chain that
-- calls a function the link does not hold.
local function height(code, functions, seen)
    if seen[code] ~= nil then
        return seen[code] or nil
    end
    seen[code] = false
    local frame = code.frameBytes
    local extent = frame
    for at, kind in ipairs(code.fixupKind) do
        if kind == selector.B26 or kind == selector.BL26 then
            local callee = functions[code.fixupName[at]]
            local child = callee and height(callee, functions, seen)
            if not child then
                return nil
            end
            extent = math.max(extent, child + (kind == selector.BL26 and frame or 0))
        end
    end
    seen[code] = extent

    return extent
end

-- `words`, each four little-endian bytes.
local function wordBytes(words)
    local parts = {}
    for index, word in ipairs(words) do
        parts[index] = string.char(word & 255, (word >> 8) & 255, (word >> 16) & 255, (word >> 24) & 255)
    end

    return table.concat(parts)
end

-- The program at `fixture`, a path under the checkout without its `.nupp`,
-- as the bundle the bridge runs with the bundle runtime, and the kit its
-- compiler needs for that runtime (nupp.compiler.pe.tierup): the handler
-- graphs, and where the linked runtime has what their code calls.
local function program(fixture)
    local case = guestbuild.declareProgram(fixture)

    -- As the producer makes a bundle of the bundle runtime
    -- (nupp.core.guestprogramproducer), with the link kept: the kit names
    -- places in it.
    local source = guestbuild.guest(case, "normal", sharedcache.directory("kernels"), false)
    assert(#source.chunks == 0, "the program carries no binary chunks")
    local output = shim.build(source, source.selected, SCRATCH)
    local packed = writer.encode(source.executable, source.scopes, output.dispatch, #output.words * 4, source.raises)
    local bundle = transport.encode("aarch64", output.entry, wordBytes(output.words), packed.bytes, SCRATCH, 1)
    local r = derived()
    local symbols, heights, seen = {}, {}, {}
    for _, g in pairs(r.graphs) do
        eachCall(g, function(declaration)
            local name = calleeOf(declaration)
            local code = source.selected[name]
            local at = output.named[name]
            local spills = code and height(code, source.selected, seen)
            if at and spills then
                symbols[name], heights[name] = at, spills
            end
        end)
    end
    local branches = {}
    for _, name in ipairs(BRANCHES) do
        branches[opcode(name)] = true
    end
    local jmp = opcode("Jmp")
    local kit = {
        graphs = r.graphs,
        effects = r.effects,
        units = {handlers.STEP_MODULE},
        branches = branches,
        dispatch = r.context.DISPATCH_TABLE.value,
        templates = r.context.TEMPLATES.value,
        record = {
            pc = r.tiering.RECORD_PC.value,
            code = r.tiering.RECORD_CODE.value,
            count = r.tiering.RECORD_COUNT.value,
            context = r.tiering.RECORD_CONTEXT.value,
            answer = r.tiering.RECORD_ANSWER.value,
            answerBytes = r.tiering.RECORD_ANSWER_BYTES.value
        },
        refused = r.tiering.REFUSED.value,
        again = r.tiering.AGAIN.value,
        -- EXACT_INTEGER_CHAIN (nupp.compiler.vm.corelibrary): two integer
        -- operators answered early, or nil to have their instructions run.
        shortcuts = {opcode = opcode("LibCall"), ids = {[254] = true}, none = opcode("Nil")},
        anchor = {opcode = jmp, offset = output.dispatch[jmp + 1]},
        symbols = symbols,
        heights = heights,
        extent = output.callBytes,
        options = {speculate = true},
        calls = r.calls
    }

    return bundle, kit
end

local stageDir = assert(arg[1], "usage: stage.lua STAGE_DIR")
os.execute("mkdir -p " .. quote(stageDir))
local bundle, kit = program("bench/compare/workloads")
write(stageDir .. "/program.bundle", bundle)
write(stageDir .. "/kit.bin", background.encode(kit))
local status, output = shellRun("sh " .. quote(paths.root .. "/scripts/native-libraries") .. " libffi")
assert(status == 0, "libffi did not build: " .. output)
local prefix = assert(output:match("([^\r\n]+)\r?\n?$"))
assert(fs.mkdir(stageDir .. "/lib") or true)
assert(fs.copyFile(prefix .. "/lib/libnuppffi", stageDir .. "/lib/libnuppffi"), "cannot stage libffi")
print(bridge())
