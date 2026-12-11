-- Tier-up in the running runtime (partial-evaluation compiler, Decision 13;
-- runtime contracts 5.3): the back edges of `Jmp`, `JmpIf` and `JmpIfNot`
-- count per loop header (nupp.runtime.core.tiering), the edge that trips the
-- counter stitches the function at run time, and the next edge at that header
-- enters the code through `native.enter`, with no compiler process. A hot loop
-- (tests/core/catalog-pe-tierup.nupp) runs on the bridge as the bundle runtime
-- builds it: with NUPP_CORE_JIT=1 it compiles one function and enters it, and
-- agrees with the interpreter, under a collection at every allocation and
-- under a budget that stops it, too; without the variable nothing compiles.
-- pehandlertest.lua measures what the counter costs the three handlers.
local test = require("assert")
local paths = require("helpers.paths")
local fs = require("nupp.compiler.fs")
local sharedcache = require("nupp.core.sharedcache")
local guestbuild = require("nupp.core.guestbuild")
local producer = require("nupp.core.guestprogramproducer")
local transport = require("nupp.core.transportbundle")
local selector = require("nupp.compiler.s0.select")
local harness = dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
local M = {}

local quote = harness.quote
local CASE = "peTierUp"
local SCRATCH = 1048576
-- spin(5000): 2500 flips and the last count, as an integer value.
local RESULT = 0x7FFF000000263928
-- A budget the loop runs out of after it tiers up.
local BUDGET = 2000
-- The tiered runs' counters, for the measure report.
local REPORT = paths.root .. "/build/pe-tierup-runs.md"

local held

-- The fixture staged where the guest build's project finds it, as
-- tests/core/guests/run.lua stages every fixture.
local function stage()
    local file = assert(io.open(paths.tests .. "/core/catalog-pe-tierup.nupp", "rb"))
    local text = file:read("a")
    file:close()
    local dir = paths.root
    for _, part in ipairs({"build", "core-guest-programs", "source", "nupp", "core"}) do
        dir = dir .. "/" .. part
        assert(fs.exists(dir) or fs.mkdir(dir), dir)
    end
    assert(fs.writeFile(dir .. "/catalogpetierup.nupp", text))
end

-- The case's guest build and its selected, linked units.
local function built()
    if held then
        return held
    end
    stage()
    local cache = sharedcache.directory("kernels")
    held = {
        source = guestbuild.guest(CASE, "normal", cache, false),
        selected = producer.selectUnits(CASE, "normal", tostring(SCRATCH), cache)
    }

    return held
end

-- A uint64 constant `name` of runtime module `module`, from its source.
local function constant(module, name)
    local file = assert(io.open(paths.root .. "/src/" .. module:gsub("%.", "/") .. ".nupp", "rb"))
    local text = file:read("a")
    file:close()

    return tonumber((assert(text:match("export const " .. name .. ": uint64 = (%d+)ULL"), name)))
end

-- The states tier-up spells out are the service scope's.
function M.tieringsStatesAreTheServiceScopes()
    test.eq(constant("nupp.runtime.core.tiering", "UNASKED"), constant("nupp.runtime.core.guestscope", "JIT_UNASKED"))
    test.eq(constant("nupp.runtime.core.tiering", "OFF"), constant("nupp.runtime.core.guestscope", "JIT_OFF"))
end

-- How far below the context's arena base `code` and what it calls spill, as
-- the link measures a call chain (nupp.core.link).
local function height(code, functions, seen)
    seen = seen or {}
    if seen[code] then
        return seen[code]
    end
    local frame = code.frameBytes
    local extent = frame
    for at, kind in ipairs(code.fixupKind) do
        if kind == selector.B26 or kind == selector.BL26 then
            local child = height(assert(functions[code.fixupName[at]], code.fixupName[at]), functions, seen)
            extent = math.max(extent, child + (kind == selector.BL26 and frame or 0))
        end
    end
    seen[code] = extent

    return extent
end

-- Stitched code is entered by a handler's tail call, on the arena frame the
-- handler had: each template's frame, with the chain its calls make, fits
-- the extent the runtime gives its handlers.
function M.templateFramesFitTheHandlersFrame()
    local b = built()
    local functions, extent = b.source.selected, b.selected.callBytes
    test(extent > 0, "the runtime has a handler frame")
    local checked = 0
    for op, t in pairs(b.source.templates.templates) do
        local code = {frameBytes = t.frameBytes, fixupKind = {}, fixupName = {}}
        for i, call in ipairs(t.calls) do
            code.fixupKind[i], code.fixupName[i] = selector.BL26, call.name
        end
        local need = height(code, functions)
        test(need <= extent, ("opcode %d spills %d bytes past the handlers' %d"):format(op, need, extent))
        checked = checked + 1
    end
    test(checked >= 7, "every templated opcode is checked")
end

-- The bundle's bytes, as tests/core/guests/run.lua encodes a selection.
local function bundleBytes(selected)
    local words = {}
    for i, word in ipairs(selected.words) do
        words[i] = string.char(word & 255, (word >> 8) & 255, (word >> 16) & 255, (word >> 24) & 255)
    end
    local data = selected.dataHex:gsub("..", function(pair)
        return string.char(tonumber(pair, 16))
    end)

    return transport.encode("aarch64", selected.entry, table.concat(words), data, selected.scratchBytes, 1)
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

-- One run of the bundle at `dir` with `input`: its status, its result word
-- (nil when it published none) and the `gc jitcode` and `gc jitenter` lines
-- it printed (nil when absent).
local function run(tool, dir, input, jit)
    write(dir .. "/in.bin", input)
    os.remove(dir .. "/out.bin")
    local status, text = harness.shellRun(
        ("%s GC_STATS=1 %s %s %s %s"):format(
            jit and "env NUPP_CORE_JIT=1" or "env -u NUPP_CORE_JIT",
            quote(tool),
            quote(dir .. "/program.bundle"),
            quote(dir .. "/in.bin"),
            quote(dir .. "/out.bin")
        )
    )
    local out = read(dir .. "/out.bin")
    local result
    if out and #out == 8 then
        result = 0
        for at = 8, 1, -1 do
            result = (result << 8) | out:byte(at)
        end
    end

    return {
        status = status,
        result = result,
        text = text,
        compiled = tonumber(text:match("gc jitcode (%d+)")),
        entered = tonumber(text:match("gc jitenter (%d+)"))
    }
end

local function u64(value)
    local out = {}
    for at = 0, 7 do
        out[at + 1] = string.char((value >> (at * 8)) & 255)
    end

    return table.concat(out)
end

function M.aHotLoopTiersUpAndAgreesWithTheInterpreter()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    write(dir .. "/program.bundle", bundleBytes(built().selected))
    local tool = harness.bridge()
    -- Budget, cancellation and collection mode, as the guest runner gives them.
    local inputs = {
        plain = "",
        stress = u64(-1) .. u64(0) .. u64(1),
        budget = u64(BUDGET) .. u64(0)
    }
    local interpreted, tiered = {}, {}
    for name, input in pairs(inputs) do
        interpreted[name], tiered[name] = run(tool, dir, input, false), run(tool, dir, input, true)
        test.eq(interpreted[name].compiled, nil, name .. ": nothing compiles without NUPP_CORE_JIT=1")
        test.eq(tiered[name].status, interpreted[name].status, name .. " status: " .. tiered[name].text)
        test.eq(tiered[name].result, interpreted[name].result, name .. " result")
    end
    for _, name in ipairs({"plain", "stress"}) do
        test.eq(interpreted[name].status, 0, name .. ": " .. interpreted[name].text)
        test.eq(interpreted[name].result, RESULT, name .. " result")
        -- The loop's function, and any other the run makes as hot.
        test((tiered[name].compiled or 0) >= 1, name .. ": the loop's function is compiled: " .. tiered[name].text)
        test(
            (tiered[name].entered or 0) > 0,
            name .. ": later back edges enter the compiled code: " .. tiered[name].text
        )
    end
    test(interpreted.budget.status ~= 0, "the budget stops the loop: " .. interpreted.budget.text)
    local rows = {"| run | status | compiled | entered |", "| --- | ---: | ---: | ---: |"}
    for _, name in ipairs({"plain", "stress", "budget"}) do
        local r = tiered[name]
        rows[#rows + 1] = ("| %s | %d | %s | %s |"):format(name, r.status, tostring(r.compiled), tostring(r.entered))
    end
    write(REPORT, table.concat(rows, "\n") .. "\n")
    for _, path in ipairs({"program.bundle", "in.bin", "out.bin"}) do
        os.remove(dir .. "/" .. path)
    end
    os.remove(dir)
end

return M
