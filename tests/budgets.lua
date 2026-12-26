-- Each suite's time budget, as the test suite reset's Time budgets section says
-- (specs/todo/testing/test-suite-reset.md#time-budgets).
--
-- A suite's budget is its lane's default unless it declares one here with a reason, up
-- to the 60 s the compiler checks are held to. One whose work can't be split may go
-- past that, and says why (`pastCap`). A suite is measured by the time the runner
-- records for it, loading included, summed over its slices. Every run reports the
-- suites over budget. A scheduled or dispatched run on the reference runner, a hosted
-- GitHub Linux arm64 runner, fails a suite whose cases alone run more than a quarter
-- over a budget it declares here when the triage record (tests/triage.nupp) says to
-- keep it. Loading is reported and fails nothing: it is mostly compiling what no
-- earlier suite left compiled. A suite over its lane's default is only reported, the
-- slowest first, until it is made faster or declares a budget: a default nobody
-- measured says little about a regression. A suite marked to port, merge or retire is
-- rewritten or deleted rather than held to a budget it was never written for.
--
-- The runner reads this file beside tests/groups.lua, and the budget suites call
-- it in process (tests/tools/test/suitebudgetstest.nupp).
local M = {}

--- Seconds a suite of each lane may take when it declares nothing.
M.LANES = {shared = 1, shell = 10, isolated = 10}

--- The most a suite may declare, the compiler checks' limit, unless `pastCap`
--- says why its work is one piece that takes longer.
M.CAP = 60

--- How far over its budget a kept suite may run on the reference runner.
M.SLACK = 0.25

--- Budgets above the lane's default, each with its reason. A measured suite is
--- given 1.6 times what it took, rounded up, so the slack is not spent on the
--- runner's noise.
M.DECLARED = {
    bytecodeformattest = {
        seconds = 51,
        reason = "31.8 s alone on a local Linux arm64 host on 24 December 2026, loading included: it compiles the format modules it reaches by name"
    },
    bytecodeverifytest = {
        seconds = 57,
        reason = "35.1 s alone on a local Linux arm64 host on 24 December 2026, loading included: it compiles the format and verifier modules it reaches by name"
    },
    compressionnativeprovidertest = {
        seconds = 54,
        reason = "33.2 s on the hosted Linux arm64 runner on 24 December 2026, loading included"
    },
    compressiontest = {
        seconds = 18,
        reason = "11.1 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    conformancebytecodetest = {
        seconds = 53,
        reason = "32.6 s on the hosted Linux arm64 runner on 24 December 2026, loading included"
    },
    conformancecallstest = {
        seconds = 45,
        reason = "24 s through a from-source probe on a local Linux arm64 host on 25 December 2026, loading included"
    },
    conformancecoveragetest = {
        seconds = 53,
        reason = "32.5 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    conformancehandlerstest = {
        seconds = 56,
        reason = "34.7 s at most over two hosted Linux arm64 runs on 25 December 2026, loading included: it compiles the programs its cases compile"
    },
    conformanceincrementaltest = {
        seconds = 56,
        reason = "34.7 s at most over five hosted Linux arm64 runs on 25 December 2026, loading included"
    },
    conformancelanguagetest = {
        seconds = 60,
        reason = "46.4 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    conformanceplacementtest = {
        seconds = 55,
        reason = "34.0 s on the hosted Linux arm64 runner on 24 December 2026, loading included"
    },
    conformancescalartest = {
        seconds = 60,
        reason = "38.2 s alone on a local Linux arm64 host on 24 December 2026, loading included"
    },
    conformancesuspendtest = {
        seconds = 60,
        reason = "40.0 s on the hosted Linux arm64 runner on 26 December 2026, loading included; one case takes 35 s of it"
    },
    builderstest = {
        seconds = 60,
        reason = "new on 26 December 2026, before a hosted-runner time: it generates and compiles every handler's builder and builds the graph of every conformance function"
    },
    conformancevectortest = {
        seconds = 30,
        reason = "new on 25 December 2026, before a hosted-runner time: one carrier compile and a chunk load for each of its cases"
    },
    declarationstest = {
        seconds = 60,
        reason = "37.1 s alone on a local Linux arm64 host on 24 December 2026, loading included: it parses and generates every family file"
    },
    digestboundarytest = {
        seconds = 60,
        reason = "38.3 s on the hosted Linux arm64 runner on 23 December 2026, 18% of it in its cases"
    },
    editionmigratetest = {
        seconds = 10,
        reason = "6.5 s of CPU for its cases in the dev container on 25 December 2026, loading excluded; each plan checks twice"
    },
    eventstest = {
        seconds = 60,
        reason = "48.1 s at most over five hosted Linux arm64 runs on 25 December 2026, loading included"
    },
    flattokenstest = {
        seconds = 60,
        reason = "70.5 s on the hosted Linux arm64 runner on 26 December 2026, 43.3 s of it loading; its cases reprint every Nupp file here"
    },
    gputest = {
        seconds = 55,
        reason = "34.3 s at most over five hosted Linux arm64 runs on 25 December 2026, loading included"
    },
    handlerordertest = {
        seconds = 27,
        reason = "16.5 s on the hosted Linux arm64 runner on 23 December 2026, 0% of it in its cases"
    },
    interntest = {
        seconds = 28,
        reason = "new on 24 December 2026, before a hosted-runner time: 48.7 s, 46.9 s of it loading, in a dev container where s0readertest takes 31.5 s"
    },
    jsonfastpathtest = {
        seconds = 60,
        reason = "43.1 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    nuppsuitetest = {
        seconds = 4,
        reason = "2.0 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    pooltest = {
        seconds = 9,
        reason = "5.6 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    portableiocontractstest = {
        seconds = 60,
        reason = "56.6 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    processcompat_test = {
        seconds = 20,
        reason = "12.0 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    queryenginetest = {
        seconds = 6,
        reason = "not yet measured hosted; 35.1 s in a local container where randomtest takes 31.8 s against 3.2 s hosted"
    },
    randomtest = {
        seconds = 6,
        reason = "3.2 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    s0allocationtest = {
        seconds = 16,
        reason = "9.8 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    s0arm64test = {
        seconds = 58,
        reason = "36.2 s at most over three hosted Linux arm64 runs on 25 December 2026, 0% of it in its cases"
    },
    s0framepairtest = {
        seconds = 32,
        reason = "20.0 s on the hosted Linux arm64 runner on 23 December 2026, 0% of it in its cases"
    },
    s0oracletest = {
        seconds = 52,
        reason = "32.0 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    s0readertest = {
        seconds = 11,
        reason = "6.5 s on the hosted Linux arm64 runner on 24 December 2026, loading included"
    },
    s0selectiontest = {
        seconds = 60,
        reason = "37.8 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    snapshotrecordtest = {
        seconds = 50,
        reason = "31.1 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    snapshotstoragetest = {
        seconds = 51,
        reason = "31.5 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    stencilstest = {
        seconds = 100,
        reason = "75.9 s on a local Windows host on 26 December 2026, before a hosted-runner time; nearly all of it is one build of the runtime's handlers",
        pastCap = "a stencil table is stale when any handler changes, so the check that finds it derives every handler, and the other cases read the same build"
    },
    streamadapterstest = {
        seconds = 60,
        reason = "38.0 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    structpooltest = {
        seconds = 28,
        reason = "17.2 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    suitebudgetstest = {
        seconds = 30,
        reason = "18.3 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    suitetriagetest = {
        seconds = 55,
        reason = "34.1 s on the hosted Linux arm64 runner on 24 December 2026, loading included"
    },
    syntaxtreetest = {
        seconds = 30,
        reason = "new on 25 December 2026, before a hosted-runner time: 16.9 s in a dev container, 9.3 s of it loading"
    },
    testprocesslinttest = {
        seconds = 57,
        reason = "35.6 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    unsignedtexttest = {
        seconds = 4,
        reason = "2.3 s at most over two hosted Linux arm64 runs on 25 December 2026, loading included"
    },
    xmlcodecdecodetest = {
        seconds = 60,
        reason = "53.8 s on the hosted Linux arm64 runner on 23 December 2026, 0% of it in its cases"
    },
    xmlcodecencodetest = {
        seconds = 3,
        reason = "1.7 s on the hosted Linux arm64 runner on 23 December 2026, 7% of it in its cases"
    },
    xmldifferentialtest = {
        seconds = 5,
        reason = "2.7 s on the hosted Linux arm64 runner on 23 December 2026, 3% of it in its cases"
    },
    xmlencodingtest = {
        seconds = 3,
        reason = "1.3 s on the hosted Linux arm64 runner on 23 December 2026, 3% of it in its cases"
    },
    xmlfeedstest = {
        seconds = 4,
        reason = "2.1 s on the hosted Linux arm64 runner on 23 December 2026, 0% of it in its cases"
    },
    xmlnamespacestest = {
        seconds = 3,
        reason = "1.3 s at most over four hosted Linux arm64 runs on 24 December 2026, loading included"
    },
    xmlreadertest = {
        seconds = 2,
        reason = "1.0 s on the hosted Linux arm64 runner on 23 December 2026, 1% of it in its cases"
    },
    xmlstreamingtest = {
        seconds = 60,
        reason = "46.3 s on the hosted Linux arm64 runner on 23 December 2026, 97% of it in its cases"
    },
    xmltreetest = {
        seconds = 3,
        reason = "1.3 s on the hosted Linux arm64 runner on 23 December 2026, 5% of it in its cases"
    },
    yamlbindingtest = {
        seconds = 60,
        reason = "59.0 s at most over three hosted Linux arm64 runs on 24 December 2026, loading included"
    }
}

--- The budget in seconds of SUITE in LANE, and the reason when it is declared.
function M.budget(suite, lane)
    local declared = M.DECLARED[suite]
    if declared then
        return declared.seconds, declared.reason
    end

    return M.LANES[lane] or M.LANES.shell, nil
end

--- Milliseconds each suite took in a run's suite records, its slices added up,
--- and how many of them were loading. A record the run reused from its cache
--- measured nothing and is left out.
function M.measured(records)
    local times, loads = {}, {}
    for _, record in ipairs(records) do
        local ms = tonumber(record.durationMs)
        if record.status ~= "cached" and type(record.suite) == "string" and ms then
            times[record.suite] = (times[record.suite] or 0) + ms
            loads[record.suite] = (loads[record.suite] or 0) + (tonumber(record.loadMs) or 0)
        end
    end

    return times, loads
end

--- The suites a run's RECORDS put over budget, the furthest over first. LANEOF
--- names a suite's lane.
function M.over(records, laneOf)
    local found = {}
    local times, loads = M.measured(records)
    for suite, ms in pairs(times) do
        local seconds, reason = M.budget(suite, laneOf(suite))
        local budgetMs = seconds * 1000
        if ms > budgetMs then
            found[
                #found + 1
            ] = {
                suite = suite,
                ms = ms,
                casesMs = ms - loads[suite],
                budgetMs = budgetMs,
                ratio = ms / budgetMs,
                declared = reason ~= nil,
            }
        end
    end
    table.sort(found, function(a, b)
        if a.ratio ~= b.ratio then
            return a.ratio > b.ratio
        end

        return a.suite < b.suite
    end)

    return found
end

--- Whether this process runs on the reference runner the budgets are measured on.
--- GETENV is os.getenv, or a stand-in for one.
function M.onReferenceRunner(getenv)
    return getenv("GITHUB_ACTIONS") == "true"
        and getenv("RUNNER_ENVIRONMENT") == "github-hosted"
        and getenv("RUNNER_OS") == "Linux"
        and getenv("RUNNER_ARCH") == "ARM64"
end

--- The suites of OVER that declare no budget, the slowest first: the ones to
--- make faster or to declare a budget for.
function M.undeclared(over)
    local found = {}
    for _, entry in ipairs(over) do
        if not entry.declared then
            found[#found + 1] = entry
        end
    end
    table.sort(found, function(a, b)
        if a.ms ~= b.ms then
            return a.ms > b.ms
        end

        return a.suite < b.suite
    end)

    return found
end

--- Whether this run fails a kept suite over the budget it declares: a scheduled
--- or dispatched run on the reference runner. A pull request or merge queue run
--- reports it, since one suite's hosted time varies severalfold with the compile
--- cache.
function M.enforced(getenv)
    local event = getenv("GITHUB_EVENT_NAME")

    return M.onReferenceRunner(getenv) and (event == "schedule" or event == "workflow_dispatch")
end

--- The suites of OVER that fail: kept, as DISPOSITIONOF says, with cases that run
--- more than the slack over the budget they declare, whatever loading took. A
--- lane's default budget fails none.
function M.failing(over, dispositionOf)
    local found = {}
    for _, entry in ipairs(over) do
        local most = entry.budgetMs * (1 + M.SLACK)
        if entry.declared and entry.casesMs > most and dispositionOf(entry.suite) == "keep" then
            found[#found + 1] = entry
        end
    end

    return found
end

--- Each suite's disposition in the text of tests/triage.nupp, or nil and why.
--- The record there is blocks of `suite | disposition | target | reason` lines,
--- read as text so the runner need not compile the module to judge a run.
function M.dispositions(text)
    local record = text:match("\nlocal RECORD[^\n]*= {\n(.-)\n}\n")
    if not record then
        return nil, "tests/triage.nupp has no record"
    end
    local found = {}
    for block in record:gmatch("%[==%[\n(.-)%]==%]") do
        for line in block:gmatch("[^\n]+") do
            local suite, disposition = line:match("^%s*([^|]-)%s*|%s*([^|]-)%s*|")
            if suite then
                found[suite] = disposition
            end
        end
    end

    return found
end

--- The rows `nupp test --budgets` prints: each suite's lane, budget, last
--- recorded time and the reason for a declared budget.
function M.rows(suites, laneOf, lastTimes)
    local rows = {}
    for _, suite in ipairs(suites) do
        local lane = laneOf(suite)
        local seconds, reason = M.budget(suite, lane)
        local last = tonumber(lastTimes[suite])
        rows[
            #rows + 1
        ] = {
            suite = suite,
            lane = lane,
            budget = seconds,
            last = last and last / 1000 or nil,
            over = last ~= nil and last > seconds * 1000,
            reason = reason,
        }
    end

    return rows
end

return M
