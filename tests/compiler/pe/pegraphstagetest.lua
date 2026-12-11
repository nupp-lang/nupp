-- The graph stage prototype (nupp.compiler.pe.graphstage): a run of bytecode
-- compiled into one handler-ABI native graph by specializing the derived
-- handler graphs on its instructions, lowered through the owned backend and
-- run on the bridge. Generated programs must leave what the shipped
-- interpreter's handlers leave.
--
-- `NUPP_PE_MEASURE=1 ./bin/nupp test pegraphstagetest` also measures the
-- loops pemeasuretest measures, five ways, and writes
-- build/pe-graphstage-measure.md. Run it alone on a quiet machine.
local test = require("assert")
local paths = require("helpers.paths")
local codetemplate = require("nupp.compiler.pe.codetemplate")
local loader = require("nupp.compiler.pe.templateloader")
local stitcher = require("nupp.compiler.pe.stitch")
local graphstage = require("nupp.compiler.pe.graphstage")
local harness = dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
local M = {}

local FIELDS, HALT = harness.FIELDS, harness.HALT
local opcode, encode, quote = harness.opcode, harness.encode, harness.quote
local FULL = os.getenv("NUPP_PE_MEASURE") == "1"
local ITERATIONS = FULL and 10000000 or 1000
local ROUNDS = FULL and 5 or 1
local COMPILES = FULL and 20 or 1
local REPORT = paths.root .. "/build/pe-graphstage-measure.md"
local TRUE, FALSE, CELL = 0x7ffb000000000000, 0x7ffa000000000000, 0xfffc000000004000

local function scratch()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    return dir
end

-- The whole of `program` as one graph, or nil when its first instruction
-- has no handler graph.
local function composed(s, program, options)
    if not s.graphs[program.code:byte(1)] then
        return nil
    end
    return graphstage.compose(s.graphs, program.code, 0, #program.code // 16 - 1, options)
end

-- That graph through the owned backend, as stitched code of one
-- instruction: the first. `phases` takes the backend's seconds by pass.
local function compiled(s, program, options, phases)
    local started = os.clock()
    local g = composed(s, program, options)
    if not g then
        return stitcher.stitch(s.handles, program.code, 0, #program.code // 16 - 1, s.dispatch)
    end
    if phases then
        phases.compose = (phases.compose or 0) + os.clock() - started
    end
    local op = program.code:byte(1)
    local template = codetemplate.build(g, op, "whole", phases)
    local handle = loader.loadCode(template, {opcode = op, callees = harness.CALLEES})
    local stitched = stitcher.stitch({[op] = handle}, program.code, 0, 0, s.dispatch)
    stitched.graph = g

    return stitched
end

local function agree(s, programs, options, label)
    local dir = scratch()
    local expected = harness.runInterpreted(s, programs, dir)
    local actual = harness.runStitched(s, programs, dir, function(program)
        return compiled(s, program, options)
    end)
    for p in ipairs(programs) do
        test(#actual[p] == #expected[p], label .. ": program " .. p .. " runs")
        for i, field in ipairs(FIELDS) do
            test(
                actual[p][1][i] == expected[p][1][i],
                (
                    "%s: program %d %s: %s, the interpreter %s"
                ):format(label, p, field, tostring(actual[p][1][i]), tostring(expected[p][1][i]))
            )
        end
    end
end

function M.test_generated_programs_agree_with_the_interpreter()
    if not harness.arm64() then
        return
    end
    local s = harness.built()
    local programs = harness.generate(20261211, FULL and 300 or 60)
    agree(s, programs, nil, "promoted")
    agree(s, programs, {promote = false}, "in memory")
end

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

local function show(g)
    local out = {}

    local function arg(a)
        if type(a) == "table" then
            local parts = {}
            for k, v in pairs(a) do
                parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
            end
            table.sort(parts)
            return "{" .. table.concat(parts, ",") .. "}"
        end

        return tostring(a)
    end

    local function list(values)
        local parts = {}
        for i, v in ipairs(values or {}) do
            parts[i] = arg(v)
        end

        return table.concat(parts, " ")
    end

    for _, b in ipairs(g.blocks) do
        out[#out + 1] = ("block %d (%s)"):format(b.id, list(b.params))
        for at, op in ipairs(b.op) do
            out[
                #out + 1
            ] = ("  %s:%s = %s %s"):format(tostring(b.dst[at]), tostring(g.exactTypes[b.dst[at]]), op, list(b.args[at]))
        end
        local t = b.term
        local line = "  " .. t.kind .. " " .. tostring(t.value or "") .. " " .. list(t.args)
        for _, e in ipairs(t.edges or {}) do
            line = line .. " -> " .. e.target .. "(" .. list(e.args) .. ")"
        end
        out[#out + 1] = line
    end

    return table.concat(out, "\n")
end

function M.test_dump()
    if not os.getenv("NUPP_PE_DUMP") then
        return
    end
    local s = harness.built()
    local out = {}
    for _, w in ipairs(workloads()) do
        local p = program(w)
        out[#out + 1] = "== " .. w.name .. " in memory\n" .. show(composed(s, p, {promote = false}))
        out[#out + 1] = "== " .. w.name .. " promoted\n" .. show(composed(s, p))
    end
    harness.write(paths.root .. "/build/pe-graphstage-dump.txt", table.concat(out, "\n") .. "\n")
end

local function median(values)
    table.sort(values)
    return values[(#values + 1) // 2]
end

local function elapsed(row)
    return row[#FIELDS + 1] / row[#FIELDS + 2]
end

local function same(a, b, label)
    for i, field in ipairs(FIELDS) do
        test(a[i] == b[i], label .. " " .. field .. ": " .. tostring(a[i]) .. " and " .. tostring(b[i]))
    end
end

function M.test_measure()
    if not harness.arm64() then
        return
    end
    local s = harness.built()
    local ws = workloads()
    local programs = {}
    for i, w in ipairs(ws) do
        programs[i] = program(w)
    end
    local out = {
        "# Graph stage prototype measurements\n",
        FULL and "" or "A smoke run: too few iterations to mean anything.\n"
    }
    -- What the graph stage makes of each loop.
    out[#out + 1] = "## Graphs\n"
    out[#out + 1] = "Graph instructions, and how many touch the frame's windows, per whole loop."
    out[#out + 1] = "Handlers is the sum over the loop's instructions of their unspecialized handler graphs.\n"
    out[
        #out + 1
    ] = "| loop | bytecode | graph | instructions | slot reads | slot writes | instruction reads | calls | exits |"
    out[#out + 1] = "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
    local phases, words, stitchedWords = {}, {}, {}
    for i, w in ipairs(ws) do
        local sum = {instructions = 0, slotReads = 0, slotWrites = 0, programLoads = 0, calls = 0, exits = 0}
        for _, ins in ipairs(w.body) do
            for k, v in pairs(graphstage.measure(s.graphs[ins.op])) do
                sum[k] = (sum[k] or 0) + v
            end
        end
        local rows = {
            {"handlers", sum},
            {
                "composed, window in memory",
                graphstage.measure(
                    composed(s, programs[i], {
                        promote = false
                    })
                )
            },
            {"composed, window promoted", graphstage.measure(composed(s, programs[i]))}
        }
        for _, row in ipairs(rows) do
            local m = row[2]
            out[
                #out + 1
            ] = (
                "| %s | %d | %s | %d | %d | %d | %d | %d | %d |"
            ):format(
                w.name,
                #w.body,
                row[1],
                m.instructions,
                m.slotReads,
                m.slotWrites,
                m.programLoads,
                m.calls,
                m.exits
            )
        end
        phases[i] = {}
        local made
        for _ = 1, COMPILES do
            made = compiled(s, programs[i], nil, phases[i])
        end
        words[i] = #made.words
        stitchedWords[i] = #stitcher.stitch(s.handles, programs[i].code, 0, #w.body, s.dispatch).words
    end
    out[#out + 1] = "\n## Compile time\n"
    out[#out + 1] = "Milliseconds of processor time per loop by pass, the compiler running as bytecode."
    out[#out + 1] = "Compose is the graph stage; the rest is the owned backend.\n"
    local PASSES = {"compose", "holes", "verify", "lower", "allocate", "select", "locate"}
    out[#out + 1] = "| loop | words | stitched words | " .. table.concat(PASSES, " | ") .. " | us per word |"
    out[#out + 1] = "|" .. string.rep(" --- |", #PASSES + 4)
    for i, w in ipairs(ws) do
        local row, total = {w.name, tostring(words[i]), tostring(stitchedWords[i])}, 0
        for _, pass in ipairs(PASSES) do
            local seconds = (phases[i][pass] or 0) / COMPILES
            total = total + seconds
            row[#row + 1] = ("%.2f"):format(seconds * 1e3)
        end
        row[#row + 1] = ("%.1f"):format(total * 1e6 / words[i])
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end
    -- Run time, five ways.
    local kinds = {
        {
            "interpreter",
            function(dir)
                return harness.runInterpreted(s, programs, dir)
            end
        },
        {
            "stitched",
            function(dir)
                return harness.runStitched(s, programs, dir)
            end
        },
        {
            "per-instruction C",
            function(dir)
                return harness.runInterpreted(s, programs, dir, true)
            end
        },
        {
            "graph stage, owned backend",
            function(dir)
                return harness.runStitched(s, programs, dir, function(p)
                    return compiled(s, p)
                end)
            end
        },
        {
            "graph stage, in memory, owned backend",
            function(dir)
                return harness.runStitched(s, programs, dir, function(p)
                    return compiled(s, p, {promote = false})
                end)
            end
        },
        {
            "graph stage, clang",
            function(dir)
                return harness.runInterpreted(s, programs, dir, function(p)
                    return composed(s, p)
                end)
            end
        }
    }
    local samples = {}
    for k in ipairs(kinds) do
        samples[k] = {}
        for i in ipairs(ws) do
            samples[k][i] = {}
        end
    end
    local reference
    for _ = 1, ROUNDS do
        for k, kind in ipairs(kinds) do
            local runs = kind[2](scratch())
            reference = reference or runs
            for i, w in ipairs(ws) do
                same(runs[i][1], reference[i][1], w.name .. " as " .. kind[1])
                samples[k][i][#samples[k][i] + 1] = elapsed(runs[i][1])
            end
        end
    end
    out[#out + 1] = "\n## Run time\n"
    out[
        #out + 1
    ] = "Nanoseconds per iteration, the median of "
        .. ROUNDS
        .. " runs of "
        .. ITERATIONS
        .. " iterations, by the virtual counter around the run."
    out[#out + 1] = "The interpreter is the shipped handlers as generated C (`clang -O2`).\n"
    local header = {"loop", "instructions"}
    for _, kind in ipairs(kinds) do
        header[#header + 1] = kind[1]
    end
    header[#header + 1] = "interpreter / graph stage"
    out[#out + 1] = "| " .. table.concat(header, " | ") .. " |"
    out[#out + 1] = "|" .. string.rep(" --- |", #header)
    for i, w in ipairs(ws) do
        local row, ns = {w.name, tostring(#w.body)}, {}
        for k in ipairs(kinds) do
            ns[k] = median(samples[k][i]) / ITERATIONS * 1e9
            row[#row + 1] = ("%.2f"):format(ns[k])
        end
        row[#row + 1] = ("%.2f"):format(ns[1] / ns[4])
        out[#out + 1] = "| " .. table.concat(row, " | ") .. " |"
    end
    local _, machine = harness.shellRun("sysctl -n machdep.cpu.brand_string; uname -sm")
    out[#out + 1] = "\nMachine: " .. machine:gsub("\n", " ")
    harness.write(REPORT, table.concat(out, "\n") .. "\n")
end

return M
