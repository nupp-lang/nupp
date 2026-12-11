-- Measures the baseline JIT: what building each per-opcode template costs, by
-- pass; what stitching costs per bytecode instruction, by pass; the code the
-- stitcher makes and what of it is dead; and the run time of the same loops
-- as stitched code on the bridge, under the shipped interpreter's handlers as
-- generated C, and as generated C of each instruction's handler specialized
-- to it, the code the stitcher makes compiled by the C compiler.
--
-- By default it measures little and checks that the three runs agree, so the
-- harness keeps working. `NUPP_PE_MEASURE=1` measures properly; run it alone
-- on a quiet machine:
--
--   NUPP_PE_MEASURE=1 ./bin/nupp test pemeasuretest
--
-- The report goes to build/pe-baseline-measure.md.
local test = require("assert")
local paths = require("helpers.paths")
local codetemplate = require("nupp.compiler.pe.codetemplate")
local stitcher = require("nupp.compiler.pe.stitch")
local harness = dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
local M = {}

local FIELDS, HALT, DERIVED = harness.FIELDS, harness.HALT, harness.DERIVED
local opcode, encode, quote = harness.opcode, harness.encode, harness.quote
local FULL = os.getenv("NUPP_PE_MEASURE") == "1"
-- Iterations of each loop, the samples of each run and the stitches timed.
local ITERATIONS = FULL and 10000000 or 1000
local ROUNDS = FULL and 5 or 1
local STITCHES = FULL and 2000 or 20
local REPORT = paths.root .. "/build/pe-baseline-measure.md"
local TRUE, FALSE, CELL = 0x7ffb000000000000, 0x7ffa000000000000, 0xfffc000000004000
-- `b` to the next word: a continuation that falls through.
local FALLTHROUGH = 0x14000001

-- Loops that run until the budget parks them: one charge per iteration, at
-- the back edge. Register 0 holds true, register 5 the cell.
local function workloads()
    local move, notOp, nilOp = opcode("Move"), opcode("Not"), opcode("Nil")
    local jmpIf, jmpIfNot, getCell = opcode("JmpIf"), opcode("JmpIfNot"), opcode("GetCell")
    return {
        {name = "toggle", body = {{op = notOp, a = 1, b = 1}, {op = move, a = 2, b = 1}, {op = jmpIf, a = 0, d = -3}}},
        {
            name = "moves",
            body = {
                {op = move, a = 2, b = 1},
                {op = move, a = 3, b = 2},
                {op = move, a = 4, b = 3},
                {op = move, a = 6, b = 4},
                {op = move, a = 7, b = 6},
                {op = notOp, a = 1, b = 1},
                {op = nilOp, a = 3},
                {op = jmpIf, a = 0, d = -8}
            }
        },
        {
            name = "branchy",
            body = {
                {op = notOp, a = 1, b = 1},
                {op = jmpIfNot, a = 1, d = 1},
                {op = move, a = 2, b = 1},
                {op = nilOp, a = 4},
                {op = jmpIf, a = 0, d = -5}
            }
        },
        {
            name = "cells",
            body = {
                {op = getCell, a = 3, b = 5},
                {op = move, a = 4, b = 3},
                {op = notOp, a = 1, b = 1},
                {op = jmpIf, a = 0, d = -4}
            }
        }
    }
end

local function program(w)
    local instructions = {}
    for i, ins in ipairs(w.body) do
        instructions[i] = ins
    end
    instructions[#instructions + 1] = {op = HALT}

    return {
        code = encode(instructions),
        remaining = ITERATIONS,
        cancelled = 0,
        status = 0,
        regs = {TRUE, FALSE, 0, 0, 0, CELL, 0, 0}
    }
end

local function median(values)
    table.sort(values)
    return values[(#values + 1) // 2]
end

local function us(seconds)
    return ("%.2f"):format(seconds * 1e6)
end

local function scratch()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    return dir
end

-- Seconds a run's counter reading says it took.
local function elapsed(row)
    return row[#FIELDS + 1] / row[#FIELDS + 2]
end

local PASSES = {"derive", "holes", "verify", "lower", "allocate", "select", "locate", "load"}
local STITCH_PASSES = {"inspect", "layout", "copy", "exits", "place"}

local function templateSection(s, out)
    out[#out + 1] = "## Templates, built once per opcode at build time\n"
    out[#out + 1] = "Milliseconds of processor time by pass; words are ARM64 instructions.\n"
    local header = {"opcode", "words", "continuations", "dead words"}
    for _, pass in ipairs(PASSES) do
        header[#header + 1] = pass
    end
    header[#header + 1] = "us per word"
    out[#out + 1] = "| " .. table.concat(header, " | ") .. " |"
    out[#out + 1] = "|" .. string.rep(" --- |", #header)
    for _, name in ipairs(DERIVED) do
        local code = opcode(name)
        local t, phases = s.templates[code], s.phases[code]
        local row = {name, tostring(#t.words), tostring(#t.continuations), tostring(4 * #t.continuations)}
        local total = 0
        for _, pass in ipairs(PASSES) do
            row[#row + 1] = ("%.2f"):format((phases[pass] or 0) * 1e3)
            if pass ~= "derive" and pass ~= "load" then
                total = total + (phases[pass] or 0)
            end
        end
        row[#row + 1] = us(total / #t.words)
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end
    out[#out + 1] = "\nus per word counts lowering through locating, the backend's share.\n"
end

-- Stitching one workload STITCHES times: microseconds per bytecode instruction
-- by pass, and what the code it makes holds.
local function stitchRow(s, w, p)
    local count = #p.code // 16
    local phases = {}
    local stitched
    for _ = 1, STITCHES do
        stitched = stitcher.stitch(s.handles, p.code, 0, count - 1, s.dispatch, phases)
        local started = os.clock()
        stitcher.place(stitched, 4096, 4096 + #stitched.words * 4, {
            ["nupp.runtime.core.guestops.charge"] = 0,
            ["nupp.runtime.core.guestops.fail"] = 0,
            ["nupp.runtime.core.guestops.cellHeader"] = 0,
            ["nupp.runtime.core.tiering.backEdge"] = 0
        })
        phases.place = (phases.place or 0) + os.clock() - started
    end
    local dead, fallthrough = 0, 0
    for i = 0, count - 1 do
        local t = s.templates[p.code:byte(i * 16 + 1)]
        if t then
            dead = dead + 4 * #t.continuations
        end
    end
    for _, word in ipairs(stitched.words) do
        if word == FALLTHROUGH then
            fallthrough = fallthrough + 1
        end
    end
    local row = {w.name, tostring(count), tostring(#stitched.words)}
    local total = 0
    for _, pass in ipairs(STITCH_PASSES) do
        local per = (phases[pass] or 0) / STITCHES / count
        total = total + per
        row[#row + 1] = us(per)
    end
    row[#row + 1] = us(total)
    row[#row + 1] = ("%d (%.0f%%)"):format(dead, 100 * dead / #stitched.words)
    row[#row + 1] = tostring(fallthrough)
    row[#row + 1] = tostring(5 * #stitched.exits)

    return row, {words = #stitched.words, dead = dead, fallthrough = fallthrough}
end

function M.measureTheBaselineTier()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local s = harness.built()
    local out = {
        "# Baseline JIT measurements\n",
        (
            "Mode %s: %d iterations per loop, median of %d runs, %d stitches timed.\n"
        ):format(FULL and "full" or "smoke", ITERATIONS, ROUNDS, STITCHES)
    }
    templateSection(s, out)

    out[#out + 1] = "## Stitching, at run time\n"
    out[#out + 1] = "Microseconds of processor time per bytecode instruction by pass. Dead words are the"
    out[#out + 1] = "continuation markers left in each template's code; fallthroughs are `b +4` branches"
    out[#out + 1] = "to the next instruction's code; exit words are the exit stubs.\n"
    local header = {"loop", "instructions", "words"}
    for _, pass in ipairs(STITCH_PASSES) do
        header[#header + 1] = pass
    end
    for _, column in ipairs({"total", "dead words", "fallthroughs", "exit words"}) do
        header[#header + 1] = column
    end
    out[#out + 1] = "| " .. table.concat(header, " | ") .. " |"
    out[#out + 1] = "|" .. string.rep(" --- |", #header)
    local programs = {}
    for i, w in ipairs(workloads()) do
        programs[i] = program(w)
        local row = stitchRow(s, w, programs[i])
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end

    -- Runs, interleaved by round: stitched code, the interpreter, generated C.
    local samples = {}
    for i = 1, #programs do
        samples[i] = {stitched = {}, interpreted = {}, generated = {}}
    end
    for _ = 1, ROUNDS do
        local dir = scratch()
        local stitched = harness.runStitched(s, programs, dir)
        local interpreted = harness.runInterpreted(s, programs, dir)
        local generated = harness.runInterpreted(s, programs, dir, true)
        for i = 1, #programs do
            local a, b, c = stitched[i][1], interpreted[i][1], generated[i][1]
            for f, field in ipairs(FIELDS) do
                test.eq(a[f], b[f], ("loop %d %s: stitched and interpreted"):format(i, field))
                test.eq(c[f], b[f], ("loop %d %s: generated C and interpreted"):format(i, field))
            end
            test.eq(b[4], harness.QUANTUM_STATUS, "each loop ran until its budget parked it")
            local x = samples[i]
            x.stitched[#x.stitched + 1] = elapsed(a)
            x.interpreted[#x.interpreted + 1] = elapsed(b)
            x.generated[#x.generated + 1] = elapsed(c)
        end
        os.execute("rm -rf " .. quote(dir))
    end

    out[#out + 1] = "\n## Run time\n"
    out[#out + 1] = "Nanoseconds per iteration, by the virtual counter around the run; the interpreter is"
    out[#out + 1] = "the shipped handlers as generated C (`clang -O2`) dispatched through the table, and"
    out[#out + 1] = "generated C is each instruction's derived handler specialized to it, also through"
    out[#out + 1] = "the table. Ratios are against stitched code.\n"
    out[
        #out + 1
    ] = "| loop | instructions | stitched | interpreter | generated C | interpreter / stitched | generated C / stitched |"
    out[#out + 1] = "| --- | --- | --- | --- | --- | --- | --- |"
    for i, w in ipairs(workloads()) do
        local x = samples[i]
        local a, b, c = median(x.stitched), median(x.interpreted), median(x.generated)
        local per = 1e9 / ITERATIONS
        out[
            #out + 1
        ] = (
            "| %s | %d | %.2f | %.2f | %.2f | %.2f | %.2f |"
        ):format(w.name, #w.body, a * per, b * per, c * per, b / a, c / a)
    end
    local pipe = io.popen("sysctl -n machdep.cpu.brand_string 2>/dev/null; uname -sm")
    out[#out + 1] = "\nMachine: " .. (pipe and pipe:read("a"):gsub("\n", " ") or "unknown")
    if pipe then
        pipe:close()
    end
    os.execute("mkdir -p " .. quote(paths.root .. "/build"))
    local file = assert(io.open(REPORT, "wb"))
    file:write(table.concat(out, "\n"), "\n")
    file:close()
end

-- What the stitcher leaves dead is what the templates carry: four words per
-- continuation, and a fallthrough per straight-line instruction.
function M.deadWordsAreTheContinuationMarkers()
    local s = harness.built()
    local w = workloads()[1]
    local p = program(w)
    local _, size = stitchRow(s, w, p)
    -- JmpIf's third continues at the header tier-up would enter.
    test.eq(size.dead, 4 * (1 + 1 + 3), "Not and Move one continuation each, JmpIf three")
    test(size.fallthrough >= 2, "Not and Move fall through to the next instruction")
    for _, name in ipairs(DERIVED) do
        local t = s.templates[opcode(name)]
        local markers = 0
        for at = 1, #t.words - 3 do
            for j = 1, #t.continuations do
                if codetemplate.sequence(t.words, at, codetemplate.marker(codetemplate.CONTINUATION, j)) then
                    markers = markers + 1
                end
            end
        end
        test.eq(markers, #t.continuations, name .. ": one marker per continuation")
    end
end

return M
