-- Tier-up in a running program (partial-evaluation compiler, Decision 13;
-- runtime contracts 5.3), through the route code compiled ahead of time
-- takes. A program that carries tier-up's compiler
-- (tests/compiler/pe/tierup/hot.nupp, nupp.compiler.pe.tierup) runs on the
-- bridge as the bundle runtime builds it. With NUPP_CORE_JIT=1 the back
-- edges of its loops count per header (nupp.runtime.core.tiering), a hot
-- header queues a request to the program's compile worker. The program
-- keeps running while the worker produces graph-stage code with the owned
-- backend. The header's next back edge publishes the answer and enters it.
-- Every loop answers what the
-- interpreter answers for it, a loop the compiler has no graph for is
-- refused and stays interpreted, a loop in a function a loaded chunk made
-- gets code as the program's own do, and without the variable nothing is
-- asked for and nothing compiles.
--
-- `NUPP_PE_MEASURE=1 ./bin/nupp test petieruptest` also times the loops of
-- tests/compiler/pe/tierup/measure.nupp both ways, with each compile's
-- time by pass and the allocator's time against code size, and writes
-- build/pe-tierup-measure.md. It writes the background scheduling samples
-- and emitted word counts to build/pe-tierup-background.txt. Run it alone
-- on a quiet machine (bench/jit/results.md records the measurements).
local test = require("assert")
local paths = require("helpers.paths")
local coreBridge = require("helpers.corebridge")
local fs = require("nupp.compiler.fs")
local process = require("nupp.compiler.process")
local targetlayout = require("nupp.compiler.targetlayout")
local sharedcache = require("nupp.core.sharedcache")
local guestaot = require("nupp.core.guestaot")
local guestbuild = require("nupp.core.guestbuild")
local shim = require("nupp.core.guestshim")
local writer = require("nupp.core.guestartifact")
local transport = require("nupp.core.transportbundle")
local service = require("nupp.compiler.vm.nativeservice")
local corebytecode = require("nupp.compiler.vm.corebytecode")
local selector = require("nupp.compiler.s0.select")
local handlers = require("nupp.compiler.pe.handlers")
local graphstage = require("nupp.compiler.pe.graphstage")
local runtimegraphs = require("nupp.compiler.pe.runtimegraphs")
local background = require("nupp.compiler.pe.background")
local tierup = require("nupp.compiler.pe.tierup")
local metadata = require("nupp.compiler.vm.metadata")
local M = {}

function M.guestWordsKeepAllFourBytesInLittleEndianOrder()
    local words = {0, 0x89abcdef, 0x1020304, 0x89abcdef, -1}
    local expected = "\0\0\0\0\239\205\171\137\4\3\2\1\239\205\171\137\255\255\255\255"
    test.eq(transport.wordBytes(words), expected)
    test.eq(transport.wordBytes({}), "")
end

function M.theGuestPrefixUsesTheMeasuredCallExtent()
    local link = require("nupp.core.link")
    local arm = require("nupp.compiler.s0.arm64")
    local root = {
        frameBytes = 16,
        words = {0},
        fixupWord = {1},
        fixupKind = {selector.BL26},
        fixupName = {"callee"},
        fixupAddend = {0},
    }
    local callee = {frameBytes = 32, words = {42}, fixupWord = {}, fixupKind = {}, fixupName = {}, fixupAddend = {},}
    local functions = {callee = callee}
    local ok, err = pcall(link.prepareTrusted, {root}, functions, 47)
    test(not ok and tostring(err):find("core link call-chain spill extent", 1, true), "reject before emitting")
    local extent, finish = link.prepareTrusted({root}, functions, 48)
    test.eq(extent, 48)
    local linked = finish({99, extent})
    test.eq(linked.words[2], linked.callBytes)
    test.eq(linked.offsets[1], 8)
    test.eq(linked.named.callee, 12)
    test.eq(linked.words[3], arm.bl(4))
    test.eq(linked.words[4], 42)
    test.eq(root.words[1], 0)
end

local LINUX_X64, WINDOWS_X64, DARWIN_X64 = "x86_64-unknown-linux-gnu", "x86_64-pc-windows-msvc", "x86_64-apple-darwin"
local MEASURE = os.getenv("NUPP_PE_MEASURE") == "1"
local REPORT = paths.root .. "/build/pe-tierup-measure.md"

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

local function arm64()
    local status, text = shellRun("uname -m")

    return status == 0 and (text:match("arm64") or text:match("aarch64")) ~= nil
end

local function bridge(target)
    if target == DARWIN_X64 then
        return assert(os.getenv("NUPP_TEST_ROSETTA_BRIDGE"))
    end

    return coreBridge()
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
    "GetCell"
}
local BRANCHES = {"Jmp", "JmpIf", "JmpIfNot"}
-- What a loop that calls functions holds besides: the calls, the returns,
-- and what its callees read of their closures.
local CALLING = {"CallK", "Ret", "RetN", "GetUpval", "SetCell", "LibCall"}

local function opcode(name)
    return corebytecode.describe(name).id
end

local runtime

-- The runtime's unit session, the handler graph of each compiled opcode
-- with its helpers inlined, and what each function those graphs call can do
-- to memory: one build's work, shared by the tests here.
local function derived(names)
    if runtime == nil then
        local fixtures, roots, handlerRoots = guestbuild.runtimeUnits(paths.root, false)
        runtime = runtimegraphs.open(service.buildUnits(fixtures, roots, handlerRoots))
    end

    return runtime(names or COMPILED)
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

local function readWord(bytes, first)
    local word = 0
    for at = first + 7, first, -1 do
        word = (word << 8) | bytes:byte(at)
    end

    return word
end

local function guestBundle(source, output, outputs, stale)
    local packed = writer.encode(source.executable, source.scopes, output.dispatch, #output.words * 4, source.raises)
    if output.aotKey then
        guestaot.seal(output, packed)
        if stale then
            output.words[output.aotKey] = output.words[output.aotKey] ~ 1
        end
    end

    return transport.encode("aarch64", output.entry, transport.wordBytes(output.words), packed.bytes, SCRATCH, outputs)
end

local x64Guest

-- The program at `fixture`, a path under the checkout without its `.nupp`,
-- as the bundle the bridge runs with the bundle runtime, and the kit its
-- compiler needs for that runtime (nupp.compiler.pe.tierup): the handler
-- graphs, and where the linked runtime has what their code calls.
local function program(fixture, chunk, opcodes, target)
    local case = guestbuild.declareProgram(fixture)
    -- A chunk compiles before the runtime's selection, as the guest
    -- runner's do.
    local chunkProgram = chunk and guestbuild.chunk(paths.root .. "/" .. chunk, guestbuild.version(case))
    local bundle, source, scopes, dispatch, extent
    local symbols, heights = {}, {}
    -- As the producer makes a bundle of the bundle runtime
    -- (nupp.core.guestprogramproducer), with the link kept: the kit names
    -- places in it.
    local named, spilled
    if target then
        x64Guest = x64Guest or dofile(paths.tests .. "/compiler/pe/x64guestharness.lua")
        source = x64Guest(paths.root, target, case)
        local image, linked = source.emit()
        bundle, scopes = image, source.scopes
        dispatch, extent, named = linked.dispatch, linked.extent, linked.symbols
        spilled = function(name)
            return linked.heights[name]
        end
    else
        source = guestbuild.guest(case, "normal", sharedcache.directory("kernels"), false)
        assert(#source.chunks == 0, "the program carries no binary chunks")
        local output = shim.build(source, source.selected, SCRATCH)
        bundle, scopes = guestBundle(source, output, 1), source.scopes
        dispatch, extent, named = output.dispatch, output.callBytes, output.named
        local seen = {}
        spilled = function(name)
            local code = source.selected[name]
            return code and height(code, source.selected, seen)
        end
    end
    local r = derived(opcodes)
    for _, g in pairs(r.graphs) do
        runtimegraphs.eachCall(g, function(declaration)
            local name = runtimegraphs.calleeName(declaration)
            local at, spills = named[name], spilled(name)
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
        machine = target and graphstage.X86_64 or nil,
        windows = target == WINDOWS_X64 or nil,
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
        anchor = {opcode = jmp, offset = dispatch[jmp + 1]},
        symbols = symbols,
        heights = heights,
        extent = extent,
        calls = r.calls,
        options = {speculate = true}
    }

    return bundle, kit, chunkProgram and writer.chunk(chunkProgram, scopes, target), source
end

-- One run of the bundle at `dir`: its status, its result word (nil when it
-- published none), what it wrote, and the counters it printed (nil when
-- absent): `compiled` and `entered` are the runtime's, `answered` the
-- program's compiler's.
local function run(tool, dir, jit, options)
    write(dir .. "/in.bin", "")
    os.remove(dir .. "/out.bin")
    local status, text
    if options and options.x64 then
        local environment = {
            NUPP_CORE_JIT = jit and "1" or "0",
            NUPP_TIERUP_KIT = dir .. "/kit.bin",
            NUPP_TIERUP_CHUNK = dir .. "/loaded.chunk",
            NUPP_PE_SCALAR_CASE = options.scalarCase
        }
        if not options.printed then
            environment.GC_STATS = "1"
        end
        status, text = process.captureIsolated({tool, dir .. "/program.bundle", dir .. "/in.bin", dir .. "/out.bin"}, {
            cwd = paths.root,
            env = environment,
            timeoutMs = 900000
        })
    else
        status, text = shellRun(
            (
                "env %s %s NUPP_TIERUP_KIT=%s NUPP_TIERUP_CHUNK=%s %s %s %s %s %s"
            ):format(
                options and options.printed and "-u GC_STATS" or "",
                (
                    jit and "NUPP_CORE_JIT=1" or "-u NUPP_CORE_JIT"
                ) .. (options and options.printed and "" or " GC_STATS=1"),
                quote(dir .. "/" .. (options and options.kit or "kit.bin")),
                quote(dir .. "/loaded.chunk"),
                options and options.environment or "",
                quote(tool),
                quote(dir .. "/program.bundle"),
                quote(dir .. "/in.bin"),
                quote(dir .. "/out.bin")
            )
        )
    end
    local out = read(dir .. "/out.bin")
    local result
    if out and #out == 8 then
        result = readWord(out, 1)
    end
    local refusals = {}
    for why in text:gmatch("tierup refused: ([^\n]*)") do
        refusals[#refusals + 1] = why
    end
    local loops = {}
    local asked = {}
    for name, count, of in text:gmatch("tierup loops of (%S+) (%d+) of (%d+)") do
        loops[name], asked[name] = tonumber(count), tonumber(of)
    end

    local scheduling, words = {}, {}
    for sample in text:gmatch("tierup schedule ([%d.]+)") do
        scheduling[#scheduling + 1] = assert(tonumber(sample))
    end
    for size in text:gmatch("tierup code words (%d+)") do
        words[#words + 1] = assert(tonumber(size))
    end
    -- The joined worker prints its counters before the guest's last summary.
    local compiled, entered
    for count in text:gmatch("gc jitcode (%d+)") do
        compiled = tonumber(count)
    end
    for count in text:gmatch("gc jitenter (%d+)") do
        entered = tonumber(count)
    end

    return {
        status = status,
        result = result,
        text = text,
        concurrent = tonumber(text:match("tierup concurrent work (%d+)")),
        scheduling = scheduling,
        words = words,
        compiled = compiled,
        entered = entered,
        answered = tonumber(text:match("tierup compiled (%d+)")),
        refusals = refusals,
        loops = loops,
        asked = asked
    }
end

local function directory()
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))

    return dir
end

-- A directory that holds `fixture` built: `program.bundle`, `kit.bin`, and
-- `lib`, where a bundle loads libffi from for its `cdef` calls
-- (`nupp.runtime.core.foreignabi`). Answers it with the kit.
local function stageLibrary(dir, target)
    local libffi = target == WINDOWS_X64 and "libnuppffi.dll" or "libnuppffi"
    local library
    if target == DARWIN_X64 then
        library = assert(os.getenv("NUPP_TEST_ROSETTA_LIBFFI"), "the Rosetta bridge needs its x86-64 libffi")
    elseif target == WINDOWS_X64 and os.getenv("NUPP_TEST_WIN64_LIBFFI") then
        library = os.getenv("NUPP_TEST_WIN64_LIBFFI")
    elseif target then
        local runtimePath = assert(os.getenv("NUPP_CORE_RUNTIME"), "the core runtime is not installed")
        library = assert(runtimePath:match("^(.*)[/\\][^/\\]+$")) .. "/lib/" .. libffi
    else
        local status, output = shellRun("sh " .. quote(paths.root .. "/scripts/native-libraries") .. " libffi")
        assert(status == 0, "libffi did not build: " .. output)
        library = assert(output:match("([^\r\n]+)\r?\n?$")) .. "/lib/" .. libffi
    end
    assert(fs.mkdir(dir .. "/lib"))
    assert(fs.copyFile(library, dir .. "/lib/" .. libffi), "cannot stage libffi")
end

-- The guest bundle, its tier-up kit, and its optional checked chunk.
local function staged(fixture, chunk, target)
    local bundle, kit, chunkBytes = program(fixture, chunk, nil, target)
    local dir = directory()
    write(dir .. "/program.bundle", bundle)
    write(dir .. "/kit.bin", background.encode(kit))
    if chunkBytes then
        write(dir .. "/loaded.chunk", chunkBytes)
    end
    stageLibrary(dir, target)

    return dir, kit
end

local function discard(dir, names)
    for _, name in ipairs(names) do
        os.remove(dir .. "/" .. name)
    end
    os.remove(dir .. "/lib/libnuppffi")
    os.remove(dir .. "/lib/libnuppffi.dll")
    os.remove(dir .. "/lib")
    os.remove(dir)
end

local function supported()
    return arm64() and package.config:sub(1, 1) ~= "\\"
end

local function x64Target()
    if os.getenv("NUPP_TEST_ROSETTA_BRIDGE") then
        return DARWIN_X64
    end
    if os.getenv("NUPP_TEST_WIN64_LIBFFI") then
        return WINDOWS_X64
    end
    local target = targetlayout.hostKey()
    if target == LINUX_X64 or target == WINDOWS_X64 then
        return target
    end
end

local function hasEmittedCode(code)
    return code.bytes ~= nil and #code.bytes > 0 or code.words ~= nil and #code.words > 0
end

-- A program of 16-byte instructions: an opcode, then a branch's signed
-- displacement in its second word.
local function instructions(list)
    local out = {}
    for i, each in ipairs(list) do
        local d = (each[2] or 0) & 0xffffffff
        out[i] = string.char(each[1], 0, 0, 0, d & 255, (d >> 8) & 255, (d >> 16) & 255, d >> 24) .. string.rep("\0", 8)
    end

    return table.concat(out)
end

-- The loop a header has is the instructions up to its last back edge.
function M.aLoopEndsAtItsLastBackEdge()
    local branches = {[9] = true, [10] = true}
    -- 0: nop; 1: header; 2: branch back to 1; 3: nop; 4: branch back to 1;
    -- 5: branch back to 3; 6: branch forward.
    local code = instructions({{1}, {1}, {10, -2}, {1}, {9, -4}, {9, -3}, {9, 0}})
    test.eq(tierup.lastBackEdge(code, 7, 1, branches), 4)
    test.eq(tierup.lastBackEdge(code, 7, 3, branches), 5)
    test.eq(tierup.lastBackEdge(code, 7, 0, branches), nil, "nothing branches to the first instruction")
    test.eq(tierup.lastBackEdge(code, 7, 5, branches), nil, "a later header has no edge behind it")
end

-- A graph loops when a block reaches itself.
function M.aGraphLoopsWhenABlockReachesItself()
    local function g(edges)
        local blocks = {}
        for i, targets in ipairs(edges) do
            local list = {}
            for k, target in ipairs(targets) do
                list[k] = {target = target, args = {}}
            end
            blocks[i] = {term = {kind = #list > 0 and "jump" or "dispatch", edges = list}}
        end

        return {blocks = blocks}
    end

    test.eq(tierup.loops(g({{2}, {3}, {}})), false)
    test.eq(tierup.loops(g({{2, 3}, {4}, {4}, {}})), false, "a join is no loop")
    test.eq(tierup.loops(g({{2}, {3}, {2}})), true)
    test.eq(tierup.loops(g({{2}, {2, 3}, {}})), true, "a block that branches to itself")
end

function M.compilesAWholeFunctionWithNoBackEdge()
    local target = x64Target()
    if not target and not supported() then
        return
    end
    local r = derived()
    local kit = {
        machine = target and graphstage.X86_64 or nil,
        windows = target == WINDOWS_X64 or nil,
        graphs = r.graphs,
        effects = r.effects,
        dispatch = r.context.DISPATCH_TABLE.value,
        templates = r.context.TEMPLATES.value,
        symbols = {},
        heights = {},
        extent = 1 << 20
    }
    local code = instructions({{opcode("Not")}, {opcode("Move")}, {opcode("Ret")}})
    local whole, why = tierup.compileFunction(kit, code, 3)
    test(whole ~= nil, tostring(why))
    test.eq(whole.last, 2)
    test(hasEmittedCode(whole.code))
    for exitAt = 0, 2 do
        local prefix, problem = tierup.compileFunction(kit, code, 3, exitAt)
        test(prefix ~= nil, tostring(problem))
        test.eq(prefix.last, 2)
        test(hasEmittedCode(prefix.code))
    end
end

-- Linked guest bodies keep the positions of their source definitions.
local function bodiesFor(source, fixture, names)
    local filename = assert(fixture:match("([^/]+)$")) .. ".nupp"
    local definitions = {}
    local line = 0
    for text in (assert(read(paths.root .. "/" .. fixture .. ".nupp")) .. "\n"):gmatch("([^\n]*)\n") do
        line = line + 1
        local name = text:match("^local function ([%w_]+)%(")
        if name and names[name] then
            definitions[line] = name
        end
    end
    local bodies = {}
    for _, fn in ipairs(source.executable.functions) do
        local name = fn.defined and definitions[fn.defined[1]]
        if name and fn.source and fn.source:gsub("^@", ""):match("([^/]+)$") == filename then
            assert(not bodies[name], "multiple checked bodies for " .. name)
            bodies[name] = fn
        end
    end

    return bodies
end

local function compareFunction(tool, dir, source, kit, name, body, inputs, expected, recordExit, wholeOnly)
    test(body ~= nil, "no checked body for " .. name)
    local first = wholeOnly and body.instructionCount or 0
    for each = first, body.instructionCount do
        local exitAt = each < body.instructionCount and each or nil
        local label = name .. (exitAt and " at exit " .. exitAt or " without a forced exit")
        local ok, compiled, why = pcall(tierup.compileFunction, kit, body.code, body.instructionCount, exitAt)
        test(ok, label .. ": " .. tostring(compiled))
        test(compiled ~= nil, label .. ": " .. tostring(why))
        local route = {owner = body.owner, code = compiled.code, recordExit = recordExit}
        local bundle
        if source.emit then
            bundle = source.emit(route)
        else
            bundle = guestBundle(source, shim.build(source, source.selected, SCRATCH, route), 2)
        end
        write(dir .. "/program.bundle", bundle)
        for i, options in ipairs(inputs) do
            local result = run(tool, dir, false, options)
            local sample = label .. ", sample " .. i
            test.eq(result.status, 0, sample .. ": " .. result.text)
            local actual = assert(read(dir .. "/out.bin"))
            test.eq(#actual, recordExit and 24 or 16, "output size " .. sample)
            test.eq(actual:sub(1, 8) .. (options.printed and result.text or ""), expected[i], sample)
            test.eq(readWord(actual, 9), 1, "entered " .. sample)
            if recordExit then
                local byteOffset = exitAt and exitAt * graphstage.INSTRUCTION_BYTES or -1
                test.eq(readWord(actual, 17), byteOffset, "reentered " .. sample)
            end
        end
    end
end

local function interpretFunction(tool, dir, inputs)
    local expected = {}
    for i, options in ipairs(inputs) do
        local result = run(tool, dir, false, options)
        test.eq(result.status, 0, result.text)
        local word = assert(read(dir .. "/out.bin"))
        test.eq(#word, 8)
        test(not options.printed or result.text ~= "", "the scalar fixture printed its exact result")
        expected[i] = word .. (options.printed and result.text or "")
    end

    return expected
end

function M.aCheckedFunctionCanResumeInTheInterpreter()
    local target = x64Target()
    if not target and not supported() then
        return
    end
    local fixture = "tests/compiler/pe/tierup/compiledfunction"
    local original, kit, _, source = program(fixture, nil, {"K", "Move", "Add", "Ret"}, target)
    local bodies = bodiesFor(source, fixture, {twice = true})
    local dir, tool = directory(), bridge(target)
    if target then
        stageLibrary(dir, target)
    end
    local inputs = {{x64 = target ~= nil}}
    write(dir .. "/program.bundle", original)
    local expected = interpretFunction(tool, dir, inputs)
    compareFunction(tool, dir, source, kit, "twice", bodies.twice, inputs, expected, target ~= nil)
    discard(dir, {"program.bundle", "in.bin", "out.bin"})
end

function M.aColdBundleChecksItsAheadOfTimeEntries()
    if not supported() then
        return
    end
    local fixture = "tests/compiler/pe/tierup/compiledfunction"
    local case = guestbuild.declareProgram(fixture)
    local source = guestbuild.guest(case, "normal", sharedcache.directory("kernels"), false, false, nil, true)
    local body = assert(bodiesFor(source, fixture, {twice = true}).twice)
    local unsupported = {owner = body.owner + 1, code = string.char(255), source = body.source, defined = body.defined}
    local catalog = {functions = {[body.owner + 1] = body, [unsupported.owner + 1] = unsupported}}
    local entries, refused = guestaot.compile(
        {aotUnits = source.aotUnits, selected = source.selected, executable = catalog,},
        {body.owner, unsupported.owner}
    )
    test.eq(#entries, 1, "the checked body produces a native entry")
    test.eq(#refused, 1)
    test.eq(refused[1].owner, unsupported.owner)
    test.eq(refused[1].source, unsupported.source)
    test.eq(refused[1].line, unsupported.defined[1])
    test.eq(refused[1].reason, "unsupported-entry-opcode")
    test.eq(refused[1].detail, "255")
    local dir, tool = directory(), bridge()
    write(dir .. "/program.bundle", guestBundle(source, shim.build(source, source.selected, SCRATCH), 1))
    local expected = interpretFunction(tool, dir, {{}})[1]
    local cached = shim.build(source, source.selected, SCRATCH, nil, entries, true)
    for _, stale in ipairs({false, true}) do
        local label = stale and "stale key" or "matching key"
        write(dir .. "/program.bundle", guestBundle(source, cached, 2, stale))
        local result = run(tool, dir, false, {})
        test.eq(result.status, 0, label .. ": " .. result.text)
        local output = assert(read(dir .. "/out.bin"))
        test.eq(output:sub(1, 8), expected, label .. " agrees with the interpreter")
        test.eq(output:sub(9), string.char(stale and 0 or 1) .. string.rep("\0", 7), label)
    end
    discard(dir, {"program.bundle", "in.bin", "out.bin"})
end

-- The producer's own path to a bundle with native entries: it compiles the
-- requested owner, links it and seals the key, as the test above does by hand.
function M.theProducerSealsTheEntriesItCompiles()
    if not supported() then
        return
    end
    local producer = require("nupp.core.guestprogramproducer")
    local fixture = "tests/compiler/pe/tierup/compiledfunction"
    local case = guestbuild.declareProgram(fixture)
    local source = guestbuild.guest(case, "normal", sharedcache.directory("kernels"), false, false, nil, true)
    local body = assert(bodiesFor(source, fixture, {twice = true}).twice)
    local entries, refused = guestaot.compile(source, {body.owner})
    test.eq(#entries, 1)
    test.eq(#refused, 0)
    local sealed = guestBundle(source, shim.build(source, source.selected, SCRATCH, nil, entries), 1)
    local unsealed = guestBundle(source, shim.build(source, source.selected, SCRATCH), 1)
    local produced = producer.bundled(case, SCRATCH, {body.owner})
    test.eq(produced == sealed, true, "the producer links and seals the requested entry")
    test.eq(produced == unsealed, false)
    local dir, tool = directory(), bridge()
    write(dir .. "/program.bundle", unsealed)
    local expected = interpretFunction(tool, dir, {{}})[1]
    write(dir .. "/program.bundle", produced)
    local result = run(tool, dir, false, {})
    test.eq(result.status, 0, result.text)
    test.eq(assert(read(dir .. "/out.bin")):sub(1, 8), expected)
    discard(dir, {"program.bundle", "in.bin", "out.bin"})
end

-- Every function of a program with a native entry: the run repeats the
-- interpreter's answer through returns, cells, closures and the calls
-- between them, which leave compiled code and come back into it.
function M.aProgramRunsWithEveryFunctionCompiled()
    if not supported() then
        return
    end
    local producer = require("nupp.core.guestprogramproducer")
    local fixture = "tests/compiler/pe/tierup/everyfunction"
    local case = guestbuild.declareProgram(fixture)
    local source = guestbuild.guest(case, "normal", sharedcache.directory("kernels"), false, false, nil, true)
    -- The program's own functions, with the closure.
    local owners = {}
    for _, body in ipairs(source.executable.functions) do
        local named = body.source and body.source:gsub("^@", ""):match("([^/]+)$") == "everyfunction.nupp"
        -- The module body opens with a table, which stays bytecode.
        if named and body.defined and body.defined[1] > 0 then
            owners[#owners + 1] = body.owner
        end
    end
    test(#owners >= 6, "the program's functions are in the catalog")
    local entries, refused = guestaot.compile(source, owners)
    test.eq(#refused, 0, refused[1] and refused[1].reason .. " " .. tostring(refused[1].detail))
    test.eq(#entries, #owners)
    local dir, tool = directory(), bridge()
    write(dir .. "/program.bundle", producer.bundled(case, SCRATCH))
    local expected = interpretFunction(tool, dir, {{}})[1]
    write(dir .. "/program.bundle", producer.bundled(case, SCRATCH, owners))
    local result = run(tool, dir, false, {})
    test.eq(result.status, 0, result.text)
    test.eq(assert(read(dir .. "/out.bin")):sub(1, 8), expected)

    -- A call that leaves compiled code comes back into it: the caller is
    -- entered again at the instruction its call returns to, so the run
    -- enters native code more often than one that knows first entries only.
    local function entered(cache)
        local observed = shim.build(source, source.selected, SCRATCH, nil, cache, true)
        write(dir .. "/program.bundle", guestBundle(source, observed, 2))
        local counted = run(tool, dir, false, {})
        test.eq(counted.status, 0, counted.text)
        local output = assert(read(dir .. "/out.bin"))
        test.eq(output:sub(1, 8), expected)

        local a, b, c, d = output:byte(9, 12)

        return a | (b << 8) | (c << 16) | (d << 24)
    end

    local first = {}
    for i, entry in ipairs(entries) do
        first[i] = {owner = entry.owner, code = entry.code}
    end
    local once, again = entered(first), entered(entries)
    test(once > 0, "functions are entered at their first instructions")
    test(again > once, ("returns enter compiled code: %d entries, %d without"):format(again, once))
    discard(dir, {"program.bundle", "in.bin", "out.bin"})
end

local SCALAR_CORPUS = paths.tests .. "/compiler/pe/corpus/"

-- Use the scalar evaluator's definitions and inputs. An environment choice
-- keeps the guest entry from treating those calls as compile-time constants.
local function scalarFixture(fixture, module, names, cases, target)
    local original = assert(read(SCALAR_CORPUS .. "scalar.nupp"))
    local definitions = assert(original:match("^(.*)\nreturn {\n"))
    local source = {
        "module " .. module,
        definitions,
        'local result = switch assert(os.getenv("NUPP_PE_SCALAR_CASE")) do'
    }
    local inputs = {}
    for _, name in ipairs(names) do
        local options = {}
        for i, sample in ipairs(cases[name]) do
            local args = {}
            for k, value in ipairs(sample) do
                args[k] = tostring(value)
            end
            local key = name .. i
            source[#source + 1] = ('    case "%s" -> %s(%s)'):format(key, name, table.concat(args, ", "))
            options[
                i
            ] = {
                environment = "NUPP_PE_SCALAR_CASE=" .. quote(key),
                scalarCase = key,
                x64 = target ~= nil,
                printed = true
            }
        end
        inputs[name] = options
    end
    source[#source + 1] = '    else -> error("unknown scalar fixture case")'
    source[#source + 1] = "end"
    -- A boxed int64 such as fibPair(93) cannot cross the raw result word.
    source[#source + 1] = "print(result)"
    source[#source + 1] = "export = 0"
    write(paths.root .. "/" .. fixture .. ".nupp", table.concat(source, "\n") .. "\n")

    return inputs
end

function M.theScalarCorpusResumesAtEachBoundary()
    local target = x64Target()
    if not target and not supported() then
        return
    end
    local cases = dofile(SCALAR_CORPUS .. "scalarsamples.lua")
    local names = {}
    for name in pairs(cases) do
        names[#names + 1] = name
    end
    table.sort(names)
    local opcodes = {}
    for _, name in ipairs(guestbuild.dispatchedHandlers()) do
        if name ~= "Invalid" then
            opcodes[#opcodes + 1] = name
        end
    end
    local dir, tool = directory(), bridge(target)
    if target then
        stageLibrary(dir, target)
    end
    local module = "pegraphscalar" .. assert(dir:match("[%w]+$")):lower()
    local fixture = "build/" .. module
    local inputs = scalarFixture(fixture, module, names, cases, target)
    local original, kit, _, source = program(fixture, nil, opcodes, target)
    local bodies = bodiesFor(source, fixture, cases)
    local expected = {}
    write(dir .. "/program.bundle", original)
    for _, name in ipairs(names) do
        expected[name] = interpretFunction(tool, dir, inputs[name])
    end
    for _, name in ipairs(names) do
        compareFunction(tool, dir, source, kit, name, bodies[name], inputs[name], expected[name])
    end
    if not target then
        kit.options.disabled = {vectorize = true}
        for _, name in ipairs(names) do
            compareFunction(tool, dir, source, kit, name, bodies[name], inputs[name], expected[name], false, true)
        end
    end
    os.remove(paths.root .. "/" .. fixture .. ".nupp")
    os.remove(paths.root .. "/build/core-guest-programs/source/" .. module .. ".nupp")
    discard(dir, {"program.bundle", "in.bin", "out.bin"})
end

-- The compiler refuses what it cannot compile soundly, before it maps a
-- page: a header whose opcode has no graph, a header nothing branches back
-- to, a call the kit does not place and a frame past the handlers'.
function M.theCompilerRefusesWhatItDoesNotHold()
    local target = x64Target()
    if not target and not supported() then
        return
    end
    local r = derived()
    local jmp, move, ret = opcode("Jmp"), opcode("Move"), opcode("Ret")
    local kit = {
        machine = target and graphstage.X86_64 or nil,
        windows = target == WINDOWS_X64 or nil,
        graphs = r.graphs,
        effects = r.effects,
        branches = {[jmp] = true},
        dispatch = r.context.DISPATCH_TABLE.value,
        templates = r.context.TEMPLATES.value,
        symbols = {},
        heights = {},
        extent = 1 << 20,
        options = {speculate = true}
    }
    runtimegraphs.eachCall(r.graphs[jmp], function(declaration)
        local name = runtimegraphs.calleeName(declaration)
        kit.symbols[name], kit.heights[name] = 0, 64
    end)
    local loop = instructions({{move}, {jmp, -2}})
    local made, why = tierup.compile(kit, loop, 2, 0)
    test(made ~= nil, "a loop of a move compiles: " .. tostring(why))
    test.eq(made.last, 1)
    test(hasEmittedCode(made.code), "it has code")

    local function refusal(code, count, header, with)
        local changed = {}
        for k, v in pairs(kit) do
            changed[k] = v
        end
        for k, v in pairs(with or {}) do
            changed[k] = v
        end
        local answer, reason = tierup.compile(changed, code, count, header)
        test.eq(answer, nil, "refused")

        return reason
    end

    test.contains(refusal(instructions({{ret}, {jmp, -2}}), 2, 0), "no handler graph")
    test.contains(refusal(instructions({{move}, {jmp, 0}}), 2, 0), "no back edge")
    test.contains(refusal(instructions({{move}, {ret}, {jmp, -3}}), 3, 0), "no loop is left in the code")
    test.contains(refusal(loop, 2, 2), "outside the function")
    -- Without speculation the back edge's charge is a call in the loop.
    test.contains(refusal(loop, 2, 0, {symbols = {}, options = {}}), "does not place")
    test.contains(refusal(loop, 2, 0, {extent = 16, options = {}}), "past the handlers'")
end

function M.hotLoopsTierUpAndAgreeWithTheInterpreter()
    local target = x64Target()
    if target == nil and not supported() then
        return
    end
    local dir = staged("tests/compiler/pe/tierup/hot", "tests/compiler/pe/tierup/loaded", target)
    local tool, options = bridge(target), target and {x64 = true} or nil
    local interpreted, tiered = run(tool, dir, false, options), run(tool, dir, true, options)
    test.eq(interpreted.status, 0, "interpreted: " .. interpreted.text)
    test.eq(tiered.status, 0, "tiered: " .. tiered.text)
    test(interpreted.result ~= nil, "the program answers")
    test.eq(tiered.result, interpreted.result, "the two ways agree: " .. tiered.text)
    -- The low bits count the loops whose later runs repeated the first.
    test.eq(interpreted.result & 15, 13, "every interpreted loop repeats itself")
    test.eq(tiered.result & 15, 13, "every tiered loop repeats itself: " .. tiered.text)
    test.eq(interpreted.compiled, nil, "nothing counts without NUPP_CORE_JIT=1")
    test.eq(interpreted.answered, nil, "nothing is asked for without NUPP_CORE_JIT=1")
    test.eq(interpreted.concurrent, nil, "the compile worker stays off without NUPP_CORE_JIT=1")
    test((tiered.concurrent or 0) > 0, "the workload continues while compilation is pending")
    test(#tiered.scheduling > 0, "scheduling reports its own elapsed time")
    test.eq(#tiered.words, tiered.answered, "every published response reports its generated size")
    if os.getenv("NUPP_PE_MEASURE") == "1" then
        local samples, sizes = {}, {}
        for i, duration in ipairs(tiered.scheduling) do
            samples[i] = ("%.6f"):format(duration)
        end
        for i, words in ipairs(tiered.words) do
            sizes[i] = tostring(words)
        end
        write(
            paths.root .. "/build/pe-tierup-background.txt",
            table.concat(samples, " ") .. "\n" .. table.concat(sizes, " ") .. "\n"
        )
    end
    -- The programs whose loops are of opcodes the kit has graphs for get
    -- code, `loaded`'s, which a loaded chunk made, among them; the others
    -- leave the kit on every turn or at the header. `wraps` multiplies and
    -- adds in one expression past what an integer holds: its shortcut call
    -- is compiled as the two operators, which leave where it overflows.
    local compiles = {
        integers = true,
        floats = true,
        branches = true,
        nested = true,
        wraps = true,
        early = true,
        texts = true,
        counted = true,
        loaded = true
    }
    for _, name in ipairs({
        "integers",
        "floats",
        "branches",
        "nested",
        "wraps",
        "mixed",
        "early",
        "calls",
        "tables",
        "texts",
        "counted",
        "refused",
        "loaded"
    }) do
        local count = tiered.loops[name]
        test(count ~= nil, name .. " says how many of its loops got code: " .. tiered.text)
        test.eq(
            (count or 0) > 0,
            compiles[name] == true,
            name .. " gets code only where the kit holds its loop: " .. tiered.text
        )
    end
    test.eq(tiered.asked.loaded, 1, "a loaded chunk's loop asks for its code: " .. tiered.text)
    -- The compiler's own loops claim most of the header records before
    -- `nested` runs: both its loops still find one.
    test.eq(tiered.asked.nested, 2, "nested asks for both its loops: " .. tiered.text)
    test((tiered.answered or 0) >= 8, "the compiler answers the hot loops with code: " .. tiered.text)
    test.eq(tiered.compiled, tiered.answered, "the runtime publishes what the compiler answered: " .. tiered.text)
    test((tiered.entered or 0) > 1000, "later back edges enter the code: " .. tiered.text)
    local refused = {}
    for _, why in ipairs(tiered.refusals) do
        refused[why] = true
    end
    test(refused["the header's opcode has no handler graph"], "a header with no graph is refused: " .. tiered.text)
    test(refused["no loop is left in the code"], "a loop that leaves on every turn is refused: " .. tiered.text)
    discard(dir, {"program.bundle", "kit.bin", "loaded.chunk", "in.bin", "out.bin"})
end

-- Loops that call functions continue into them in the code they get
-- (graphstage.compose's `callee`): the call cache names what each call
-- entered, and the code agrees with the interpreter, the turns that enter
-- another function than the cache holds and the calls past the depth the
-- code continues to included.
function M.loopsContinueThroughTheirCalls()
    if x64Target() ~= nil or not supported() then
        return
    end
    local opcodes = {}
    for _, name in ipairs(COMPILED) do
        opcodes[#opcodes + 1] = name
    end
    for _, name in ipairs(CALLING) do
        opcodes[#opcodes + 1] = name
    end
    local bundle, kit, chunk = program("tests/compiler/pe/tierup/calls", "tests/compiler/pe/tierup/reloaded", opcodes)
    local dir = directory()
    write(dir .. "/program.bundle", bundle)
    write(dir .. "/kit.bin", background.encode(kit))
    write(dir .. "/loaded.chunk", chunk)
    stageLibrary(dir)
    local tool = bridge()
    local interpreted, tiered = run(tool, dir, false), run(tool, dir, true)
    test.eq(interpreted.status, 0, "interpreted: " .. interpreted.text)
    test.eq(tiered.status, 0, "tiered: " .. tiered.text)
    test(interpreted.result ~= nil, "the program answers")
    test.eq(tiered.result, interpreted.result, "the two ways agree: " .. tiered.text)
    test.eq(tiered.result & 15, 8, "every tiered loop repeats itself: " .. tiered.text)
    -- Every program but the one whose call enters two functions in turn
    -- gets code: that one's cache entry may be either's when the compiler
    -- looks.
    local always = {
        direct = true,
        chain = true,
        captured = true,
        dynamic = true,
        iterated = true,
        recursive = true,
        chained = true
    }
    for _, name in ipairs({
        "direct",
        "chain",
        "captured",
        "dynamic",
        "alternating",
        "iterated",
        "recursive",
        "chained"
    }) do
        local inlined = tonumber(tiered.text:match("tierup loops of " .. name .. " %d+ of %d+ inlined (%d+)"))
        local compiled = (tiered.loops[name] or 0) > 0
        test(compiled or not always[name], name .. " gets code: " .. tiered.text)
        test.eq((inlined or 0) > 0, compiled, name .. "'s code continues through its calls: " .. tiered.text)
    end
    test((tiered.entered or 0) > 1000, "later back edges enter the code: " .. tiered.text)
    -- A loop through a function of a loaded chunk gets code; reloading
    -- another function of the chunk leaves it that code, and reloading the
    -- one it continues into has it ask and get code again. The answers
    -- agreeing above says each run called the body current then.
    test.eq(tiered.text:match("tierup reload first (%d+ %d+)"), "1 1", "the loop gets code: " .. tiered.text)
    test.eq(
        tiered.text:match("tierup reload unrelated (%d+ %d+)"),
        "0 0",
        "an unrelated reload leaves the loop its code: " .. tiered.text
    )
    test.eq(
        tiered.text:match("tierup reload replaced (%d+ %d+)"),
        "1 1",
        "the loop compiles again after its callee's reload: " .. tiered.text
    )
    test(not tiered.text:find("kept the old body", 1, true), "the reload changes what the loop calls: " .. tiered.text)
    test(not interpreted.text:find("kept the old body", 1, true), "interpreted, too: " .. interpreted.text)
    discard(dir, {"program.bundle", "kit.bin", "loaded.chunk", "in.bin", "out.bin"})
end

-- The loops of tests/compiler/pe/tierup/measure.nupp, timed interpreted
-- and tiered up by the program itself. Only under NUPP_PE_MEASURE=1.
function M.measuredLoops()
    if not MEASURE or not supported() then
        return
    end
    local dir, kit = staged("tests/compiler/pe/tierup/measure")
    local tool = bridge()
    local rows = {
        "| loop | iterations | interpreted ns | tiered ns | tiered, integers ns | interpreted / tiered | compile ms |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"
    }
    local runs = {}
    -- The plain kit's compiles, the least of the runs: milliseconds by
    -- loop and pass, the allocator's instructions by loop, and by size of
    -- synthetic loop its instructions and the allocator's and the whole
    -- compile's milliseconds.
    local passes, instructions, sizes, codes = {}, {}, {}, {}
    for _, variant in ipairs({{"plain", {speculate = true}}, {"integers", {speculate = true, integers = true}}}) do
        kit.options = variant[2]
        write(dir .. "/" .. variant[1] .. ".bin", background.encode(kit))
        local best = {}
        for _ = 1, 3 do
            local r = run(tool, dir, true, {kit = variant[1] .. ".bin"})
            test.eq(r.status, 0, r.text)
            if variant[1] == "plain" then
                for name, count, fields in r.text:gmatch("passes (%S+) (%d+) ([^\n]*)") do
                    local row = passes[name] or {}
                    passes[name], instructions[name] = row, tonumber(count)
                    for pass, ms in fields:gmatch("(%S+)=([%d.]+)") do
                        row[pass] = math.min(row[pass] or math.huge, tonumber(ms))
                    end
                end
                for name, words, hash in r.text:gmatch("code (%S+) (%d+) (%x+)") do
                    codes[name] = words .. " words, " .. hash
                end
                for count, made, allocation, whole in r.text:gmatch("scale (%d+) (%d+) ([%d.]+) ([%d.]+)") do
                    local key = tonumber(count)
                    local size = sizes[key] or {instructions = tonumber(made), allocate = math.huge, whole = math.huge}
                    size.allocate = math.min(size.allocate, tonumber(allocation))
                    size.whole = math.min(size.whole, tonumber(whole))
                    sizes[key] = size
                end
            end
            for name, iterations, cold, hot, compile in r.text:gmatch(
                "measure (%S+) (%d+) ([%d.]+) ([%d.]+) ([%d.]+)"
            ) do
                local row = best[name] or {iterations = tonumber(iterations), cold = math.huge, hot = math.huge}
                row.cold = math.min(row.cold, tonumber(cold))
                row.hot = math.min(row.hot, tonumber(hot))
                row.compile = tonumber(compile)
                best[name] = row
            end
        end
        runs[variant[1]] = best
    end
    local names = {}
    for name in pairs(runs.plain) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local plain, integers = runs.plain[name], runs.integers[name]
        rows[
            #rows + 1
        ] = (
            "| %s | %d | %.2f | %.2f | %.2f | %.2f | %.0f |"
        ):format(
            name,
            plain.iterations,
            plain.cold,
            plain.hot,
            integers and integers.hot or 0,
            plain.cold / plain.hot,
            plain.compile
        )
    end
    discard(dir, {"program.bundle", "kit.bin", "plain.bin", "integers.bin", "in.bin", "out.bin"})
    -- Each pass's milliseconds by loop, the passes that took longest first.
    local loops, totals, order = {}, {}, {}
    for name, row in pairs(passes) do
        loops[#loops + 1] = name
        for pass, ms in pairs(row) do
            if totals[pass] == nil then
                order[#order + 1] = pass
            end
            totals[pass] = (totals[pass] or 0) + ms
        end
    end
    table.sort(loops)
    table.sort(order, function(x, y)
        return totals[x] > totals[y] or totals[x] == totals[y] and x < y
    end)
    local header, rule, counts, longest = {"| pass |"}, {"| --- |"}, {"| instructions |"}, {"| longest |"}
    local code = {"| code |"}
    for _, name in ipairs(loops) do
        header[#header + 1] = " " .. name .. " |"
        rule[#rule + 1] = " ---: |"
        counts[#counts + 1] = " " .. instructions[name] .. " |"
        code[#code + 1] = " " .. (codes[name] or "") .. " |"
        local top = order[1]
        for _, pass in ipairs(order) do
            if (passes[name][pass] or 0) > (passes[name][top] or 0) then
                top = pass
            end
        end
        longest[#longest + 1] = " " .. top .. " |"
    end
    rows[#rows + 1] = ""
    rows[#rows + 1] = table.concat(header)
    rows[#rows + 1] = table.concat(rule)
    rows[#rows + 1] = table.concat(counts)
    for _, pass in ipairs(order) do
        local line = {"| " .. pass .. " |"}
        for _, name in ipairs(loops) do
            line[#line + 1] = (" %.2f |"):format(passes[name][pass] or 0)
        end
        rows[#rows + 1] = table.concat(line)
    end
    rows[#rows + 1] = table.concat(longest)
    rows[#rows + 1] = table.concat(code)
    rows[#rows + 1] = ""
    rows[
        #rows + 1
    ] = "| bytecode instructions | instructions | allocate ms | allocate us per instruction | compile ms |"
    rows[#rows + 1] = "| ---: | ---: | ---: | ---: | ---: |"
    local counted = {}
    for count in pairs(sizes) do
        counted[#counted + 1] = count
    end
    table.sort(counted)
    for _, count in ipairs(counted) do
        local size = sizes[count]
        rows[
            #rows + 1
        ] = (
            "| %d | %d | %.2f | %.2f | %.2f |"
        ):format(count, size.instructions, size.allocate, size.allocate * 1000 / size.instructions, size.whole)
    end
    write(REPORT, table.concat(rows, "\n") .. "\n")
    io.stderr:write(table.concat(rows, "\n"), "\n")
    test(#names > 0, "the program measured its loops")
end

return M
