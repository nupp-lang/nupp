-- The differential with no skip list (differential.lua): each chunk and
-- module instance of differentialcases.lua through `functiongraph`, as
-- `nupp run` runs it, and routed, as the build runs it; and each generated
-- program under each option set, compiled by the graph stage and run on the
-- interpreter, on arm64, the one host the graph stage runs on.
--
-- An ordinary suite run, with none of the settings below, runs the chunks
-- and module instances for 10 s. CI's Differential job runs every kind,
-- capped: NUPP_DIFFERENTIAL_BUDGET seconds of cases, touched areas first by
-- the paths listed one a line
-- in the file NUPP_DIFFERENTIAL_CHANGED names, then an order seeded by
-- NUPP_DIFFERENTIAL_SEED, the head commit. NUPP_DIFFERENTIAL_ALL=1, as the
-- nightly run and a dispatch set it, runs every case with no cap. The
-- report is written to build/differential.md for the job summary.
local test = require("assert")
local paths = require("helpers.paths")
local scratchdir = require("helpers.scratchdir")
local tagged = require("nupp.compiler.vm.taggedprofile")
local route = require("nupp.compiler.pe.route")
local M = {}

local HERE = paths.tests .. "/compiler/pe/"
local cases = dofile(HERE .. "differentialcases.lua")
local differential = dofile(HERE .. "differential.lua")
local skips = dofile(HERE .. "differentialskips.lua")
local VERSION = cases.VERSION

local function chunkCase(case)
    return function()
        local lowered = cases.ran(case, cases.bytes(case, tagged.forVersion(VERSION)))
        if not lowered:find("^boolean:true") then
            return "functiongraph raised: " .. lowered
        elseif case.expected and lowered ~= case.expected then
            return "functiongraph answers " .. lowered .. " for " .. case.expected
        end
        local routed = cases.ran(case, cases.bytes(case, route.profile(tagged.forVersion(VERSION))))
        if routed ~= lowered then
            return "routed answers " .. routed .. " where functiongraph answers " .. lowered
        end
    end
end

local function moduleCase(case)
    return function()
        local problems = {}
        local plain = cases.moduleRan(case, tagged.forVersion(VERSION))
        if plain ~= case.expected then
            problems[#problems + 1] = "functiongraph answers " .. plain .. " for " .. case.expected
        end
        local fell = {}
        local routed = cases.moduleRan(case, route.profile(tagged.forVersion(VERSION)), fell)
        if routed ~= case.expected then
            problems[#problems + 1] = "routed answers " .. routed .. " for " .. case.expected
        end
        local met = {}
        for _, owner in ipairs(fell) do
            local said = false
            for at, pattern in ipairs(case.falls or {}) do
                if owner.why:find(pattern, 1, true) then
                    said, met[at] = true, true
                end
            end
            if not said then
                problems[#problems + 1] = "functiongraph built " .. owner.name .. ": " .. owner.why
            end
        end
        for at, pattern in ipairs(case.falls or {}) do
            if not met[at] then
                problems[#problems + 1] = "no owner fell for: " .. pattern
            end
        end
        if #problems > 0 then
            return table.concat(problems, "; ")
        end
    end
end

-- The graph-stage cases: one per program of each option set. The harness,
-- the bridge and each set's interpreted answers are made once, by `setup`,
-- before the cap starts.
local function graphStageCases(out)
    local harness = dofile(HERE .. "codeharness.lua")
    if not harness.arm64() then
        return false
    end
    local shared, expected = {}, {}
    local listed

    local function setup()
        if not shared.s then
            shared.s = harness.built()
            -- No programs: this only builds the bridge, once.
            harness.runCompiled(shared.s, {}, scratchdir.make())
            -- Each set's interpreted answers, the oracle its cases compare.
            for _, set in ipairs(cases.GRAPH_STAGE.sets) do
                expected[set] = harness.runInterpreted(shared.s, cases.programsOf(set, listed), scratchdir.make())
            end
        end

        return shared.s, listed
    end

    out.setup = setup

    listed = harness.generate(cases.GRAPH_STAGE.seed, cases.GRAPH_STAGE.count)
    for _, set in ipairs(cases.GRAPH_STAGE.sets) do
        local count = #cases.programsOf(set, listed)
        for p = 1, count do
            out[#out + 1] = {
                id = ("graphstage:%s:%d"):format(set.label:gsub("[^%w]+", "-"), p),
                kind = "graphstage",
                run = function()
                    local s, generated = setup()
                    local programs = cases.programsOf(set, generated)
                    local options = {effects = s.effects}
                    for k, v in pairs(set.options or {}) do
                        options[k] = v
                    end
                    local actual = harness.runCompiled(s, {programs[p]}, scratchdir.make(), function(program)
                        return harness.compiled(s, program, options)
                    end)
                    local want = expected[set][p]
                    if #actual[1] ~= #want then
                        return ("%d runs, the interpreter %d"):format(#actual[1], #want)
                    end
                    for i, field in ipairs(harness.FIELDS) do
                        if actual[1][1][i] ~= want[1][i] then
                            return (
                                "%s: %s, the interpreter %s"
                            ):format(field, tostring(actual[1][1][i]), tostring(want[1][i]))
                        end
                    end
                end,
            }
        end
    end

    return true
end

local function readLines(path)
    local out = {}
    local handle = path and io.open(path, "rb")
    if handle then
        for line in handle:lines() do
            if line ~= "" then
                out[#out + 1] = line
            end
        end
        handle:close()
    end

    return out
end

-- base-passes: it holds two lowerings to each other, which agree on this base
function M.everyCaseAgreesWithinTheCap()
    local all = {}
    for _, case in ipairs(cases.CHUNKS) do
        all[#all + 1] = {id = "chunk:" .. case.name, kind = "chunk", run = chunkCase(case)}
    end
    for _, case in ipairs(cases.MODULES) do
        all[#all + 1] = {id = "module:" .. case.name, kind = "module", run = moduleCase(case)}
    end
    -- An ordinary suite run, with none of the settings, takes the chunks and
    -- module instances alone: pegraphstagetest runs the graph-stage
    -- programs beside it, and their setup costs most of a minute.
    local asked = os.getenv("NUPP_DIFFERENTIAL_BUDGET") or os.getenv("NUPP_DIFFERENTIAL_ALL") == "1"
    local graphStage = asked and graphStageCases(all)
    -- The graph stage's handlers and the bridge are built once, before the
    -- cap starts: they are what every graph-stage case runs on, not a case.
    local setupSeconds = os.time()
    if graphStage then
        all.setup()
    end
    setupSeconds = os.time() - setupSeconds
    local options = {
        skips = skips,
        seed = os.getenv("NUPP_DIFFERENTIAL_SEED") or "0",
        touched = differential.touched(readLines(os.getenv("NUPP_DIFFERENTIAL_CHANGED"))),
        budget = os.getenv("NUPP_DIFFERENTIAL_ALL") ~= "1"
        and (tonumber(os.getenv("NUPP_DIFFERENTIAL_BUDGET") or "") or 10)
        or nil,
    }
    local report = differential.run(all, options)
    local text = differential.render(report, options)
    if graphStage then
        text = text .. (
            "\nBuilding the graph stage's handlers and the bridge took %d s before the cap.\n"
        ):format(setupSeconds)
    elseif asked then
        text = text .. "\nThe graph-stage cases need arm64, so this host ran none.\n"
    else
        text = text .. "\nAn ordinary suite run leaves the graph-stage cases to pegraphstagetest.\n"
    end
    local handle = io.open(paths.root .. "/build/differential.md", "wb")
    if handle then
        handle:write(text)
        handle:close()
    end
    test.eq(#report.failures, 0, text)
end

-- The order, the cap and the skip rules, on cases that answer at once. Each
-- fake case spends one second of `fakeClock`.
local now = 0

local function fakeClock()
    return now
end

local function fakes(ids)
    local out = {}
    for _, id in ipairs(ids) do
        local kind = id:match("^(%a+):")
        out[#out + 1] = {
            id = id,
            kind = kind,
            run = function()
                now = now + 1
                if id:find("bad", 1, true) then
                    return "differs"
                end
            end
        }
    end

    return out
end

-- base-passes: it tests the differential's own order, which lives in tests/
function M.theCapRunsTouchedAreasFirstAndListsWhatItDidNotReach()
    test.eq(next(differential.touched({"src/nupp/compiler/s0/nativegraph.nupp"})), "graphstage")
    local touched = differential.touched({"src/nupp/compiler/vm/functiongraph.nupp", "docs/x.md"})
    test(touched.chunk and touched.module and not touched.graphstage)
    local all = fakes({"graphstage:a:1", "graphstage:a:2", "chunk:x", "module:y", "graphstage:a:3"})
    local ordered = differential.order(all, {chunk = true, module = true}, "abc")
    test.eq(ordered[1].kind ~= "graphstage" and ordered[2].kind ~= "graphstage", true)
    -- Another seed takes the others in another order, and one seed is stable.
    local again = differential.order(all, {}, "abc")
    local other = differential.order(all, {}, "def")
    local same = differential.order(all, {}, "abc")

    local function ids(list)
        local out = {}
        for i, case in ipairs(list) do
            out[i] = case.id
        end

        return table.concat(out, " ")
    end

    test.eq(ids(again), ids(same))
    test(ids(again) ~= ids(other), ids(again))
    -- A budget of two seconds reaches two cases and lists the other three;
    -- no budget reaches all five.
    local report = differential.run(all, {budget = 2, seed = "abc", clock = fakeClock})
    test.eq(report.ran, 2)
    test.eq(#report.notReached, 3)
    test.eq(report.notReached[1], again[3].id)
    report = differential.run(all, {seed = "abc", clock = fakeClock})
    test.eq(report.ran, 5)
    test.eq(#report.notReached, 0)
end

-- base-passes: it tests the differential's own skip rules, which live in tests/
function M.aSkipNeedsAReasonAndFailsOnceItsCasePasses()
    local all = fakes({"chunk:bad", "chunk:good", "module:fine"})
    local report = differential.run(all, {skips = {["chunk:bad"] = "routed loses the sign"}})
    test.eq(#report.failures, 0, table.concat(report.failures, "\n"))
    test.eq(report.skippedFailing[1], "chunk:bad: differs")
    report = differential.run(all, {skips = {["chunk:good"] = "flaky once"}})
    test.eq(#report.failures, 2, table.concat(report.failures, "\n"))
    test(table.concat(report.failures, "\n"):find("chunk:good: passes, so its skip has outlived its reason", 1, true))
    report = differential.run(all, {skips = {["chunk:bad"] = " ", ["chunk:gone"] = "old"}})
    test.eq(#report.failures, 2, table.concat(report.failures, "\n"))
    test(table.concat(report.failures, "\n"):find("chunk:bad: a skip needs a written reason", 1, true))
    test(table.concat(report.failures, "\n"):find("chunk:gone: the skip names no case", 1, true))
    -- A skip of a kind this run did not build is left to the run that builds it.
    report = differential.run(all, {skips = {["graphstage:promoted:1"] = "loses a carry"}})
    test.eq(#report.failures, 1, table.concat(report.failures, "\n"))
    test.eq(report.failures[1], "chunk:bad: differs")
    report = differential.run(fakes({"chunk:bad"}), {})
    test.eq(report.failures[1], "chunk:bad: differs")
    test(differential.render(report, {}):find("### Failures", 1, true))
end

return M
