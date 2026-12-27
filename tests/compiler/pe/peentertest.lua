-- Entering compiled code at an address (partial-evaluation compiler,
-- `baseline-enter`): a handler's `native.enter(address, pc, regs, ints,
-- floats, ctx, frame)` tail-calls the handler-ABI code at `address` with the
-- six handler arguments, so no native frame is nested per entry (runtime
-- contracts 5.1, 6.1). The handler is derived as the step function's are, from
-- a fixture beside it in the runtime's unit session (enter/nupp/core/
-- peenter.nupp), and enters through the owned backend, where code the graph
-- stage compiled runs and exits to the interpreter at a pc, and through
-- generated C, where the code at the address follows the generated runtime's
-- handler convention.
local test = require("assert")
local paths = require("tests.helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local service = require("nupp.compiler.vm.nativeservice")
local units = require("nupp.compiler.pe.units")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local coreform = require("nupp.compiler.pe.coreform")
local handlers = require("nupp.compiler.pe.handlers")
local handlergraph = require("nupp.compiler.cemit.handlergraph")
local sink = require("nupp.compiler.backend.nativegraph")
local allocate = require("nupp.compiler.backend.allocate")
local selector = require("nupp.compiler.backend.arm64.select")
local ir = require("nupp.compiler.backend.ir")
local cclosure = require("nupp.compiler.cemit.closure")
local cmodules = require("nupp.compiler.cemit.modules")
local harness = dofile(paths.tests .. "/compiler/pe/codeharness.lua")
local M = {}

local FIXTURE = "nupp.core.peenter"
local FIXTURE_PATH = paths.root .. "/tests/compiler/pe/enter/nupp/core/peenter.nupp"
local FIELDS, quote = harness.FIELDS, harness.quote
-- `blr xN` and `br xN`, their register cleared.
local BLR, BR = 0xd63f0000, 0xd61f0000

local cached

-- The harness's runtime build with the fixture in it, and the fixture's
-- handler derived from that build.
local function entering()
    if cached then
        return cached
    end
    local s = harness.built({moduleName = FIXTURE, path = FIXTURE_PATH, include = "tests/compiler/pe/enter"})
    local m = coreform.desugar(s.build.session.tree(FIXTURE).root, FIXTURE_PATH)
    cached = {s = s, build = s.build, graph = handlers.derive(m, 0, s.build).graph}

    return cached
end

function M.theHandlerEndsInAnEntry()
    local g = entering().graph
    graph.verify(g)
    local entries = 0
    for _, block in ipairs(g.blocks) do
        test(block.term.kind ~= "dispatch", "an entry, not a dispatch")
        if block.term.kind == "enter" then
            entries = entries + 1
            test.eq(#block.term.args, 7, "the address and the six handler arguments")
            for i = 2, 7 do
                test.eq(block.term.args[i], i - 1, "handler argument " .. (i - 1) .. " passed through")
            end
        end
    end
    test.eq(entries, 1)
end

-- The native lowering of the checked fixture ends in the same entry.
function M.checkedSourceLowersToAnEntry()
    local e = entering()
    local owner = e.build.session.module(FIXTURE).exports.step
    local g = units.graph(owner, service.options(e.build.catalog, owner), nativegraph)
    graph.verify(g)
    local kinds = {}
    for _, block in ipairs(g.blocks) do
        kinds[#kinds + 1] = block.term.kind
        if block.term.kind == "enter" then
            test.eq(#block.term.args, 7)
        end
    end
    test.eq(table.concat(kinds, " "), "enter")
end

-- The handler lowered by the owned backend, before selection.
local function lowered()
    local e = entering()
    local stepOwner = e.build.session.module(handlers.STEP_MODULE).exports.step
    local context = e.build.session.module("nupp.runtime.core.context")

    return sink.compilerGraph(e.graph, "enter", stepOwner, nil, context).machine
end

-- The handler's machine code from the owned backend.
local function machine()
    local f = lowered()

    return selector.run(f, allocate.run(f, selector.target()))
end

-- The owned backend's entry is one tail call of the address with the
-- handler's own six parameters, in the order it was given them: pc, the
-- value, integer and float windows, the context and the frame.
function M.theOwnedBackendEntersWithTheHandlersArgumentsInOrder()
    local f = lowered()
    local tail = ir.opcode("return_call_indirect")
    local found = 0
    for at, op in ipairs(f.op) do
        if op == tail then
            found = found + 1
            local first = f.firstArg[at]
            test.eq(f.nargs[at], 7, "the address and the six handler arguments")
            for i = 1, 6 do
                test.eq(f.args[first + i], f.params[i], "handler argument " .. i .. " in place")
            end
        end
    end
    test.eq(found, 1)
end

-- One run of `bundle` on the bridge with `input`, its files temporary.
local function run(tool, bundle, input)
    local files = {os.tmpname(), os.tmpname(), os.tmpname()}
    harness.write(files[1], bundle)
    harness.write(files[2], input)
    local status, text = harness.shellRun(
        ("%s %s %s %s"):format(quote(tool), quote(files[1]), quote(files[2]), quote(files[3]))
    )
    local row = status == 0 and harness.unwords(harness.source(files[3])) or nil
    for _, path in ipairs(files) do
        os.remove(path)
    end
    test(row ~= nil, "the bundle on the bridge: " .. text)

    return row
end

-- Each program's compiled code entered through the handler and called
-- directly leaves the same frame window, context and exit: the exit
-- dispatches to the interpreter's handler at a pc, from the entry's stack.
-- pegraphstagetest.lua holds the code called directly to the interpreter.
function M.aHandlerEntersCompiledCodeThatExitsToTheInterpreterAtAPc()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local code = machine()
    test.eq(#code.fixupName, 0, "the entry calls nothing")
    local branches = 0
    for _, word in ipairs(code.words) do
        test(word & 0xfffffc1f ~= BLR, "the entry calls through no register")
        branches = branches + (word & 0xfffffc1f == BR and 1 or 0)
    end
    test.eq(branches, 1, "the entry branches to the code")
    local s = entering().s
    local tool = harness.bridge()
    local exits, compiled = 0, 0
    for p, program in ipairs(harness.generate(5, 8)) do
        local made = harness.compiled(s, program)
        local starting = made and {code = made, entry = 0}
        compiled = compiled + (made and 1 or 0)
        local input = harness.words(harness.inputOf(program))
        local called = run(tool, harness.bundle(s, starting, program.code), input)
        local entered = run(tool, harness.bundle(s, starting, program.code, code.words), input)
        for f, field in ipairs(FIELDS) do
            test.eq(entered[f], called[f], ("program %d %s"):format(p, field))
        end
        if entered[6] ~= 0 then
            exits = exits + 1
            test.eq(entered[#FIELDS + 3], 0, ("program %d: the exit runs on the entry's stack"):format(p))
        end
    end
    test(exits > 0, "some program exits to the interpreter")
    test(compiled > 0, "some program starts in compiled code")
end

-- The C runtime emitter (nupp.compiler.cemit) writes the fixture's checked
-- source as a handler whose entry is a tail call through NUPP_ENTER, so C
-- nests no frame per entry. The emitter loads the runtime through the same
-- build the other tests share.
function M.cemitEmitsASourceEntryAsATailCall()
    local build = entering().build
    local buildUnits = service.buildUnits
    service.buildUnits = function()
        return build
    end
    local ok, state = pcall(cclosure.load, paths.root)
    service.buildUnits = buildUnits
    assert(ok, state)
    cmodules.prepare(state)
    local c = table.concat(cmodules.source(state, state.modules[FIXTURE]), "\n")
    test(c:find("NUPP_MUSTTAIL return NUPP_ENTER(", 1, true), c)
    test(not c:find("NUPP_DISPATCH", 1, true), c)
end

-- In generated C the entry is the same tail call, of the code at the address
-- as this runtime's `nupp_handler` (nuppcore.h's NUPP_ENTER).
function M.generatedCEntersThroughTheRuntimesHandlerConvention()
    local g = entering().graph
    local c = handlergraph.emit(g, "entering")
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "enter" then
            local args = {}
            for i, a in ipairs(block.term.args) do
                args[i] = "v" .. a
            end
            local call = "NUPP_MUSTTAIL return NUPP_ENTER(" .. table.concat(args, ", ") .. ");"
            test(c:find(call, 1, true), c)
        end
    end
    test(not c:find("NUPP_DISPATCH", 1, true), c)
end

return M
