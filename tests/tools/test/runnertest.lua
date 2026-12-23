-- The runner is itself a command-line program. Exercise a fresh copy so this
-- test can observe exactly what a person sees, without recursing into this
-- repository's own suite.
local test = require("assert")

local regex = require("regex")
local ROOTPATTERN = regex.compile([[(?s)^@(.+)/tests/]])
local STAGEDPATTERN = regex.compile([[[^/\\]+$]])
local FIXTUREKEYPATTERN = regex.compile([[([^/\\]+)$]])
local BUNDLEDRUNNERCARRIESSTRUCTUREDCASESFIXTURESANDEXACTRERUNSPATTERN = regex.compile([=[^[/\\]]=])
local BUNDLEDRUNNERCARRIESSTRUCTUREDCASESFIXTURESANDEXACTRERUNSPATTERN2 = regex.compile([=[^[A-Za-z]:[/\\]]=])
local DIGITSPATTERN = regex.compile([[[0-9]+]])
local FIXTUREKEYPATTERN2 = regex.compile([=[[^A-Za-z0-9\-._]]=])
local M = {}

local ROOT = ROOTPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)
if not ROOT then
    local p = assert(io.popen("pwd"))
    ROOT = p:read("*l")
    p:close()
end
ROOT = ROOT:replace("\\", "/")
-- Started as processes: the subject is the runner and its workers.
local NUPP = require("helpers.nuppcommand").unless(os.getenv("NUPP_TEST_BIN"))

local function read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

local function write(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

-- The runner a person runs. `nupp test` builds it as build/nupp-test and starts
-- it from the project root, where it loads tests/run.lua; started from a
-- temporary project that holds a copy of tests/run.lua, it is that copy.
local RUNNER = ROOT .. "/build/nupp-test"

-- On the native core `nupp test` runs the runner the compiler carries rather
-- than building one (project.test), so the runner a person runs is that
-- command: a script that starts it, put in place by rename so a shard never
-- starts a half-written one.
local function coreRunner()
    local script = ROOT .. "/build/nupp-test-core"
    -- Staged beside it: from a temporary directory on another volume `mv` is
    -- a copy, which is not atomic, and complains that it cannot keep that
    -- directory's group.
    local scratch = os.tmpname()
    os.remove(scratch)
    local staged = script .. "." .. STAGEDPATTERN:find(scratch)?.text
    write(staged, ("#!/bin/sh\nexec %s test --internal-runner \"$@\"\n"):format(NUPP))
    assert(os.execute(("chmod +x %q && mv -f %q %q"):format(staged, staged, script)) == 0, "cannot stage " .. script)

    return script
end

do
    local built = io.open(RUNNER, "rb")
    if built then
        built:close()
    elseif rawget(_G, "__nupp_load_image") == nil then
        RUNNER = coreRunner()
    end
end

-- base-passes: the shell setup is in tests/run.lua and moves with the test files.
function M.windowsShellRemainsAvailableWhenASuiteReplacesPopen()
    local source = read(ROOT .. "/tests/run.lua")
    local first = assert(source:index("-- The suites predate Windows support"))
    local last = assert(source:index("local caseDefinitions", first))
    local setup = assert(
        loadstring(
            "local _G, package, os, io, require = ...\n" .. source:sub(
                first,
                last - 1
            ) .. "\nreturn runnerShell.popen, runnerShell.execute",
            "@nupp:test-runner"
        )
    )

    local temporary = os.tmpname()
    os.remove(temporary)
    local packageMock = {config = "\\", loaded = {}}
    local processIo = {open = io.open}
    local received
    local closes = 0
    local executed
    local args = {
        getenv = function(name)
            return name == "NUPP_BASH" and "C:/Program Files/Git/bin/bash.exe" or nil
        end,
        tmpname = function()
            return temporary
        end,
        remove = os.remove,
        execute = function(command)
            executed = command
            return 0
        end,
    }

    local function standardPopen(command, mode)
        received = {command, mode}
        return {
            read = function()
                return "piece report"
            end,
            close = function()
                closes = closes + 1
                return true
            end,
        }
    end

    local function standardIo(name)
        test.eq(name, "nupp.runtime.standardio")
        processIo.popen = standardPopen
        return {popen = standardPopen}
    end

    local popen, execute = setup({}, packageMock, args, processIo, standardIo)
    test(processIo.popen ~= standardPopen, "the test wrapper installs over the provider")
    processIo.popen = function()
        error("the suite's replacement is not the runner's shell")
    end
    args.execute = processIo.popen

    local pipe = popen("printf 'piece report'", "r")
    test.eq(read(temporary .. ".sh"), "printf 'piece report'\n")
    test.eq(pipe:read("*a"), "piece report")
    pipe:_drop()
    test.eq(pipe:close(), true)
    test.eq(closes, 1)
    test.eq(received[1][1], "C:/Program Files/Git/bin/bash.exe")
    test.eq(received[1][2], temporary .. ".sh")
    test.eq(received[2], "r")
    test.eq(io.open(temporary .. ".sh", "rb"), nil)
    test.eq(execute("printf 'piece report'"), 0)
    test(executed:has("C:/Program Files/Git/bin/bash.exe"))
end

-- The suite's records as data. Decoded here rather than through the runner's
-- own codec, which only a running runner preloads.
local function decode(text)
    local json = require("serde.json")
    local value, reason = json.decodevalue(text, json.NULL)
    if reason ~= nil then
        error(reason, 2)
    end

    return value
end

-- Standard output goes to a file rather than a pipe, so the runner sees an
-- ordinary file-backed stream on every platform; `runJson` leaves standard
-- error out of the document because progress marks belong there.
local function runRedirected(dir, args, stderr)
    local outputPath = os.tmpname()
    local command = (
        "cd %q && NUPP_TEST_BUILD=%q %q %s >%q %s"
    ):format(dir, dir .. "/build", RUNNER, args or "", outputPath, stderr)
    os.execute(command)
    local output = read(outputPath)
    os.remove(outputPath)

    return (output:replace("\r\n", "\n"))
end

local function run(dir, args)
    return runRedirected(dir, args, "2>&1")
end

local function runJson(dir, args)
    return runRedirected(dir, args, "2>/dev/null")
end

-- A temporary project holding a copy of the runner, for a case to add suites to.
local function copiedRunner()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    return dir
end

-- A nested runner that printed no summary is the case these invocations exist to
-- catch, and it is also the case where the output alone says nothing. Which
-- command ran, how it ended, and everything it did write are all evidence, and
-- none of the three is recoverable after the fact.
--
-- The status has to travel back through the pipe. LuaJIT's `close` on a popened
-- file answers `true` whatever the child exited with, so a run that died and a
-- run that returned unexpected output are indistinguishable from the handle;
-- the shell that ran the command is asked instead. Its answer is read back out
-- of the output with a Lua pattern, so the marker is spelled without any of the
-- characters that are magic in one.
local EXIT = "@@nupp_test_exit:"

local function capturedRun(command)
    local pipe = assert(io.popen(("%s; printf '%s%%d@@\\n' $?"):format(command, EXIT)))
    local output = pipe:read("*a") or ""
    pipe:close()
    local status = tonumber(output:match(EXIT .. "(%d+)@@"))
    output = output:gsub(EXIT .. "%d+@@\n?", "")

    return output, {command = command, output = output, status = status}
end

local function runRepositoryRunner(args)
    return capturedRun(("cd %q && %q %s 2>&1"):format(ROOT, RUNNER, args))
end

-- What the named invocations did, whole. Summarising here would drop exactly the
-- part a report that went missing is hiding in, and a byte count separates output
-- that was never written from output that was written and lost in capture.
local function evidence(...)
    local parts = {}
    for index = 1, select("#", ...) do
        local invocation = select(index, ...)
        local ending = invocation.status and tostring(invocation.status) or "with an unreported status"
        local shape = "\n$ %s\nexited %s, wrote %d bytes:\n%s"
        parts[#parts + 1] = shape:format(invocation.command, ending, #invocation.output, invocation.output)
    end

    return table.concat(parts)
end

function M.discoversNestedLuaAndNuppSuitesWithoutRunningFixtures()
    local dir = os.tmpname()
    os.remove(dir)
    local fs = require("nupp.compiler.fs")
    assert(fs.mkdir(dir .. "/tests/stdlib/table"))
    assert(fs.mkdir(dir .. "/tests/compiler/check"))
    assert(fs.mkdir(dir .. "/src"))
    write(dir .. "/nupp.lua", 'return {include = {"src"}, build = {entries = {"main"}}}\n')
    write(dir .. "/src/main.nupp", "return true\n")
    write(dir .. "/tests/roottest.lua", "return {root = function() assert(1 + 1 == 2) end}\n")
    write(dir .. "/tests/stdlib/table/nestedluatest.lua", "return {nested = function() assert(2 + 2 == 4) end}\n")
    write(
        dir .. "/tests/compiler/check/nestednupptest.nupp",
        [[
local M = {}
function M.typed(): nil
    local answer: integer = 42
    assert(answer == 42)
end
return M
]]
    )
    for _, name in ipairs({
        "fixtures",
        "corpus",
        "sessions",
        "helpers",
        "data",
        "node_modules",
        ".git",
        ".rocks",
        "build"
    }) do
        assert(fs.mkdir(dir .. "/tests/stdlib/" .. name .. "/nested"))
        write(dir .. "/tests/stdlib/" .. name .. "/nested/ignoredtest.lua", 'error("fixture must not load")\n')
        write(dir .. "/tests/stdlib/" .. name .. "/nested/ignoredtest.nupp", 'error("fixture must not compile")\n')
    end

    for _, jobs in ipairs({1, 2}) do
        local output, invocation = capturedRun(
            ("cd %q && %s test --jobs=%d --json 2>/dev/null"):format(dir, NUPP, jobs)
        )
        test.eq(invocation.status, 0, "nested suites failed" .. evidence(invocation))
        local report = require("testjson").decode(output)
        test.eq(report.total, 3)
        test.eq(report.passed, 3)
        local records = {}
        for _, record in ipairs(report.tests) do
            records[record.id] = record
        end
        test.matches(records["nestedluatest/nested"].file, "tests[/\\]stdlib[/\\]table[/\\]nestedluatest%.lua$")
        test.matches(records["nestednupptest/typed"].file, "tests[/\\]compiler[/\\]check[/\\]nestednupptest%.nupp$")
        test(records["roottest/root"], "root suites remain discoverable")
        if jobs == 2 then
            test(#report.shards > 0, "nested suites ran through parallel workers")
        else
            test.eq(#report.shards, 0, "a one-job run stays serial")
            test.matches(read(dir .. "/build/.nupp-test-times.json"), '"nestedluatest"', "timings are persisted")
        end
    end
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.rejectsDuplicateSuiteBasenamesAcrossDirectoriesAndLanguages()
    local dir = copiedRunner()
    local fs = require("nupp.compiler.fs")
    assert(fs.mkdir(dir .. "/tests/compiler"))
    assert(fs.mkdir(dir .. "/tests/stdlib"))
    write(dir .. "/tests/compiler/duplicatetest.lua", "return {}\n")
    for _, extension in ipairs({"lua", "nupp"}) do
        local duplicate = dir .. "/tests/stdlib/duplicatetest." .. extension
        write(duplicate, "return {}\n")
        local output, invocation = capturedRun(
            ("cd %q && NUPP_TEST_BUILD=%q %q --list-suites 2>&1"):format(dir, dir .. "/build", RUNNER)
        )
        test.eq(invocation.status, 2, "duplicate suite names were accepted" .. evidence(invocation))
        test.matches(output, "duplicate test suite duplicatetest")
        test.matches(output, "compiler/duplicatetest%.lua")
        test.matches(output, "stdlib/duplicatetest%." .. extension)
        os.remove(duplicate)
    end
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.classifiesNestedSuitesFromTheirActualSources()
    local dir = copiedRunner()
    local fs = require("nupp.compiler.fs")
    local deeper = dir .. "/tests/nested/deeper"
    assert(fs.mkdir(deeper))
    write(deeper .. "/puretest.lua", "return {passes = function() end}\n")
    write(deeper .. "/shelltest.lua", "return {passes = function() os.execute('exit 0') end}\n")
    write(deeper .. "/isolatedtest.lua", "return {passes = function() package.loaded.sentinel = nil end}\n")
    test.eq(run(dir, "--lane=shared --list-suites"), "puretest\n")
    test.eq(run(dir, "--lane=shell --list-suites"), "shelltest\n")
    test.eq(run(dir, "--lane=isolated --list-suites"), "isolatedtest\n")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.bundledRunnerCarriesStructuredCasesFixturesAndExactReruns()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/src")) == 0)
    write(dir .. "/nupp.lua", 'return {include = {"src"}, build = {entries = {"main"}}}\n')
    write(dir .. "/src/main.nupp", "return true\n")
    local fixtureKey = "runner-" .. FIXTUREKEYPATTERN2:replace(FIXTUREKEYPATTERN:find(dir)?.:get(1) or "fixture", "-")
    write(
        dir .. "/tests/featuretest.lua",
        (
            [=[
local test = require("assert")
local M = test.suite.cases(
    {{name = "alpha", value = 20}, {name = "beta", value = 22}},
    function(row) return row.name end,
    function(row)
        local path, value, reused = test.suite.fixture(%q, function(directory)
            local count = assert(io.open("fixture-productions", "ab"))
            count:write("made\n")
            count:close()
            local artifact = assert(io.open(directory .. "/answer.txt", "wb"))
            artifact:write("42")
            artifact:close()
            return {answer = 42}
        end)
        local artifact = assert(io.open(path .. "/answer.txt", "rb"))
        test.eq(artifact:read("*a"), "42")
        artifact:close()
        test.eq(value.answer, 42)
        test.eq(type(reused), "boolean")
        test.suite.fact("example.witness", {row = row.name})
        test.suite.metric("source.bytes", row.value, "bytes")
        test.suite.work("semantic.cases", 1)
        test.suite.requirecapability("runtime.lua", true, {engine = _VERSION})
    end
)
function M.unavailable()
    test.suite.requirecapability("example.absent", false, {probe = "synthetic"})
end
return M
]=]
        ):format(fixtureKey)
    )
    write(dir .. "/tests/reruntest.lua", [[
return {fails = function() error("rerun sentinel") end}
]])
    write(
        dir .. "/tests/fixturepeertest.lua",
        (
            [=[
local test = require("assert")
return {peer = function()
    local path, value = test.suite.fixture(%q, function(directory)
        local count = assert(io.open("fixture-productions", "ab"))
        count:write("made\n")
        count:close()
        local artifact = assert(io.open(directory .. "/answer.txt", "wb"))
        artifact:write("42")
        artifact:close()
        return {answer = 42}
    end)
    test.eq(value.answer, 42)
    local artifact = assert(io.open(path .. "/answer.txt", "rb"))
    test.eq(artifact:read("*a"), "42")
    artifact:close()
end}
]=]
        ):format(fixtureKey)
    )
    write(
        dir .. "/tests/fixturefailuretest.lua",
        (
            [=[
local test = require("assert")
local function consume()
    test.suite.fixture(%q, function()
        local count = assert(io.open("failed-fixture-productions", "ab"))
        count:write("made\n")
        count:close()
        error("producer sentinel")
    end)
end
return {first = consume, second = consume}
]=]
        ):format(fixtureKey .. "-failure")
    )

    local command = ("cd %q && %s test featuretest fixturepeertest --jobs=2 --json 2>/dev/null"):format(dir, NUPP)
    local output, invocation = capturedRun(command)
    test.eq(invocation.status, 0, "structured runner case failed" .. evidence(invocation))
    local report = decode(output)
    test.eq(report.total, 4)
    test.eq(report.passed, 3)
    test.eq(report.notExecuted, 1)
    test.eq(report.tests[1].id, "featuretest/alpha")
    test.matches(report.tests[1].file, "tests[/\\]featuretest%.lua$")
    test.eq(report.tests[1].facts[1].name, "example.witness")
    test.eq(report.tests[1].fixtures[1].key, fixtureKey)
    test.eq(report.tests[3].status, "not-executed")
    test.eq(report.tests[3].capabilities[1].available, false)
    test.eq(report.metrics[1].name, "semantic.cases")
    test.eq(report.metrics[1].value, 2)
    test.eq(report.metrics[2].name, "source.bytes")
    test.eq(report.metrics[2].value, 42)
    local produced, reused = 0, 0
    for _, record in ipairs(report.tests) do
        for _, fixture in ipairs(record.fixtures or {}) do
            if fixture.reused then
                reused = reused + 1
            else
                produced = produced + 1
            end
        end
    end
    test.eq(produced, 1, "one case published the shared fixture")
    test.eq(reused, 2, "the other fixture consumers reported reuse")
    test.eq(read(dir .. "/fixture-productions"), "made\n", "the fixture was produced once across cases and workers")
    local fixturePath = report.tests[1].fixtures[1].path
    if not BUNDLEDRUNNERCARRIESSTRUCTUREDCASESFIXTURESANDEXACTRERUNSPATTERN:test(fixturePath)
        and not BUNDLEDRUNNERCARRIESSTRUCTUREDCASESFIXTURESANDEXACTRERUNSPATTERN2:test(fixturePath)
    then
        fixturePath = dir .. "/" .. fixturePath
    end
    local timingsBefore = decode(read(dir .. "/build/.nupp-test-times.json"))

    local listing, listed = capturedRun(("cd %q && %s test --list-cases 2>&1"):format(dir, NUPP))
    test.eq(listed.status, 0, "case listing failed" .. evidence(listed))
    test.matches(listing, "featuretest/alpha")
    test.matches(listing, "featuretest/unavailable")

    local filteredListing, filtered = capturedRun(
        ("cd %q && %s test --case=featuretest/beta --list-cases 2>&1"):format(dir, NUPP)
    )
    test.eq(filtered.status, 0, "filtered case listing failed" .. evidence(filtered))
    test.eq(filteredListing, "featuretest/beta\n")

    local exactOutput, exact = capturedRun(
        ("cd %q && %s test --case=featuretest/beta --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(exact.status, 0, "exact case selection failed" .. evidence(exact))
    local exactReport = decode(exactOutput)
    test.eq(exactReport.total, 1)
    test.eq(exactReport.tests[1].id, "featuretest/beta")
    test.eq(exactReport.tests[1].fixtures[1].reused, true)
    test.eq(read(dir .. "/fixture-productions"), "made\n", "the fixture was reused across runs")
    local timingsAfter = decode(read(dir .. "/build/.nupp-test-times.json"))
    test.eq(timingsAfter.suites.featuretest, timingsBefore.suites.featuretest)
    test.eq(timingsAfter.cases.featuretest.alpha, timingsBefore.cases.featuretest.alpha)
    test.eq(timingsAfter.cases.featuretest.unavailable, timingsBefore.cases.featuretest.unavailable)
    test(timingsAfter.cases.featuretest.beta ~= nil)

    test(os.remove(fixturePath .. "/answer.txt"))
    local rebuiltOutput, rebuilt = capturedRun(
        ("cd %q && %s test --case=featuretest/alpha --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(rebuilt.status, 0, "corrupt fixture recovery failed" .. evidence(rebuilt))
    local rebuiltReport = decode(rebuiltOutput)
    test.eq(rebuiltReport.tests[1].fixtures[1].reused, false)
    test.eq(read(fixturePath .. "/answer.txt"), "42")
    test.eq(read(dir .. "/fixture-productions"), "made\nmade\n", "a missing artifact forced one cold production")

    write(
        dir .. "/tests/fixturealiastest.lua",
        [[
local test = require("assert")
return {distinctKeys = function()
    local paths = {}
    for _, key in ipairs({"Case-Key", "case-key", "."}) do
        local path, value = test.suite.fixture(key, function(directory)
            local artifact = assert(io.open(directory .. "/value.txt", "wb"))
            artifact:write(key)
            artifact:close()
            return {key = key}
        end)
        paths[#paths + 1] = path
        test.eq(value.key, key)
    end
    test.ne(paths[1], paths[2])
    test.ne(paths[1], paths[3])
    test.ne(paths[2], paths[3])
end}
]]
    )
    local aliasOutput, aliasRun = capturedRun(
        ("cd %q && %s test fixturealiastest --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(aliasRun.status, 0, "fixture key aliases collided" .. evidence(aliasRun))
    local aliasReport = decode(aliasOutput)
    test.eq(aliasReport.passed, 1)

    write(
        dir .. "/infrastructure-failures.json",
        [[
{"schemaVersion":1,"tests":[
  {"id":"Nupp worker 1/<shard>","suite":"Nupp worker 1","name":"<shard>","status":"failed"},
  {"id":"featuretest/<unrun>","suite":"featuretest","name":"<unrun>","status":"failed"}
]}
]]
    )
    local infrastructureOutput, infrastructure = capturedRun(
        ("cd %q && %s test --rerun=infrastructure-failures.json --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(infrastructure.status, 0, "infrastructure-report rerun failed" .. evidence(infrastructure))
    local infrastructureReport = decode(infrastructureOutput)
    test.eq(infrastructureReport.total, 3)
    test.eq(infrastructureReport.notExecuted, 1)

    write(
        dir .. "/worker-only-failure.json",
        [[
{"schemaVersion":1,"tests":[
  {"id":"Nupp worker 1/<shard>","suite":"Nupp worker 1","name":"<shard>","status":"failed"}
]}
]]
    )
    local workerOnlyOutput, workerOnly = capturedRun(
        ("cd %q && %s test --rerun=worker-only-failure.json --jobs=1 2>&1"):format(dir, NUPP)
    )
    test.eq(workerOnly.status, 2, "a worker-only failure cannot select every suite" .. evidence(workerOnly))
    test.matches(workerOnlyOutput, "contains no rerunnable failed tests")

    local failedOutput, failed = capturedRun(
        ("cd %q && %s test reruntest --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(failed.status, 1, "the seed failure had the wrong status" .. evidence(failed))
    write(dir .. "/failures.json", failedOutput)
    local rerunOutput, rerun = capturedRun(
        ("cd %q && %s test --rerun=failures.json --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(rerun.status, 1, "failure-report rerun had the wrong status" .. evidence(rerun))
    local rerunReport = decode(rerunOutput)
    test.eq(rerunReport.total, 1)
    test.eq(rerunReport.tests[1].id, "reruntest/fails")

    local fixtureFailureOutput, fixtureFailure = capturedRun(
        ("cd %q && %s test fixturefailuretest --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(fixtureFailure.status, 1, "fixture failure fan-out had the wrong status" .. evidence(fixtureFailure))
    local fixtureFailureReport = decode(fixtureFailureOutput)
    test.eq(fixtureFailureReport.failed, 2)
    test.matches(fixtureFailureReport.tests[1].failure.message, "producer sentinel")
    test.matches(fixtureFailureReport.tests[2].failure.message, "producer sentinel")
    test.eq(
        read(dir .. "/failed-fixture-productions"),
        "made\n",
        "a failed fixture was produced once for every blocked case"
    )

    local retriedOutput, retried = capturedRun(
        ("cd %q && %s test fixturefailuretest --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(retried.status, 1, "fixture retry had the wrong status" .. evidence(retried))
    decode(retriedOutput)
    test.eq(
        read(dir .. "/failed-fixture-productions"),
        "made\nmade\n",
        "a new top-level run retried the failed fixture once"
    )

    local duplicate = test.raises(function()
        test.suite.cases(
            {1, 2},
            function()
                return "same"
            end,
            function()
            end
        )
    end)
    test.matches(tostring(duplicate), "duplicate parameterized case name")
    local unsafe = test.raises(function()
        test.suite.cases(
            {
                function()
                end
            },
            function()
                return "unsafe"
            end,
            function()
            end
        )
    end)
    test.matches(tostring(unsafe), "not serialization%-safe")
    local sparse = test.raises(function()
        test.suite.cases(
            {[1] = {name = "first"}, [3] = {name = "third"}},
            function(row)
                return row.name
            end,
            function()
            end
        )
    end)
    test.matches(tostring(sparse), "dense JSON%-compatible sequence")
    local mixed = test.raises(function()
        test.suite.cases(
            {{name = "mixed", value = {[1] = "array", label = "object"}}},
            function(row)
                return row.name
            end,
            function()
            end
        )
    end)
    test.matches(tostring(mixed), "not serialization%-safe")
    local reserved = test.raises(function()
        test.suite.cases(
            {{name = "beforeAll"}},
            function(row)
                return row.name
            end,
            function()
            end
        )
    end)
    test.matches(tostring(reserved), "reserved for a lifecycle hook")
    local runnerReserved = test.raises(function()
        test.suite.cases(
            {{name = "<unrun>"}},
            function(row)
                return row.name
            end,
            function()
            end
        )
    end)
    test.matches(tostring(runnerReserved), "reserved by the test runner")
    local control = test.raises(function()
        test.suite.cases(
            {{name = "line\nbreak"}},
            function(row)
                return row.name
            end,
            function()
            end
        )
    end)
    test.matches(tostring(control), "must not contain control characters")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.bundledRunnerRecoversStaleFixtureLeasesAndKeepsFreshOnes()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)

    local function fixtureSlot(key)
        return dir .. "/build/test-fixtures/fixture-" .. digest("nupp-test-fixture\0" .. key)
    end

    assert(os.execute("mkdir -p " .. string.format("%q", fixtureSlot("wrong-shape"))) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", fixtureSlot("malformed"))) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/stalefixtest.lua",
        [[
local test = require("assert")
local function fixture(key)
    local _, value, reused = test.suite.fixture(key, function()
        return {answer = 42}
    end)
    test.eq(value.answer, 42)
    test.eq(reused, false)
end
return {
    recoversInvalidStaleLease = function() fixture("invalid-stale") end,
    recoversStaleLease = function() fixture("stale-fixture") end,
    recoversWrongShapedMetadata = function() fixture("wrong-shape") end,
    recoversMalformedMetadata = function() fixture("malformed") end,
}
]]
    )
    write(fixtureSlot("stale-fixture") .. ".lock", tostring(os.time() - 16 * 60) .. "\n")
    write(fixtureSlot("invalid-stale") .. ".lock", "not-a-timestamp\n")
    assert(os.execute("touch -t 200001010000 " .. string.format("%q", fixtureSlot("invalid-stale") .. ".lock")) == 0)
    write(fixtureSlot("fresh-fixture") .. ".lock", "not-a-timestamp\n")
    write(fixtureSlot("wrong-shape") .. "/.nupp-fixture.json", '"not fixture metadata"\n')
    write(fixtureSlot("malformed") .. "/.nupp-fixture.json", "{not-json\n")

    local output, invocation = capturedRun(
        ("cd %q && NUPP_TEST_BUILD=%q %q stalefixtest --jobs=1 --json 2>/dev/null"):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(invocation.status, 0, "stale fixture lease was not recovered" .. evidence(invocation))
    local report = decode(output)
    test.eq(report.total, 4)
    for _, record in ipairs(report.tests) do
        test.eq(record.fixtures[1].reused, false)
    end
    test.eq(decode(read(fixtureSlot("wrong-shape") .. "/.nupp-fixture.json")).version, 1)
    test.eq(decode(read(fixtureSlot("malformed") .. "/.nupp-fixture.json")).version, 1)
    test.eq(io.open(fixtureSlot("stale-fixture") .. ".lock", "rb"), nil)
    test.eq(io.open(fixtureSlot("invalid-stale") .. ".lock", "rb"), nil)
    local fresh = assert(io.open(fixtureSlot("fresh-fixture") .. ".lock", "rb"))
    fresh:close()
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- A fixture's lock names the process producing it, and the wait follows that
-- process rather than the clock. A consumer gave up after 944 s on a producer
-- that was still compiling wasmtime from source, and told the user to delete a
-- lock that was live; a new run likewise reaped any lock fifteen minutes old,
-- however alive its holder. Now a live holder is waited on whatever its age, and
-- one that has exited without publishing is reclaimed at once rather than after
-- ten minutes.
function M.fixtureWaitsFollowTheProducerNotTheClock()
    if package.config:sub(1, 1) == "\\" then
        return test.suite.skip("the holders here are POSIX background processes")
    end
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    local digest = require("nupp.compiler.project.fingerprint").contentDigest(true)

    local function fixtureSlot(key)
        return dir .. "/build/test-fixtures/fixture-" .. digest("nupp-test-fixture\0" .. key)
    end

    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build/test-fixtures")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    -- A process that has exited: its id names nobody by the time a lock does.
    assert(os.execute(("sh -c 'echo $$' > %q"):format(dir .. "/dead.pid")) == 0)
    local dead = tonumber(DIGITSPATTERN:find((read(dir .. "/dead.pid")))?.text)
    write(
        dir .. "/tests/holderfixtest.lua",
        (
            [[
local test = require("assert")
local function produce(key)
    local started = os.time()
    local _, value, reused = test.suite.fixture(key, function()
        return {answer = 42}
    end)
    test.eq(value.answer, 42)
    test.eq(reused, false)
    return os.time() - started
end
return {
    waitsOnALiveHolderWhateverItsAge = function()
        -- The holder runs until this says otherwise, two seconds from now.
        assert(os.execute(("(sleep 2; touch %%q) </dev/null >/dev/null 2>&1 &"):format(%q)) == 0)
        local waited = produce("live-holder")
        test(waited >= 1, "a live producer's lock was reaped after " .. waited .. "s")
    end,
    reclaimsAnExitedHoldersLock = function()
        local lock = assert(io.open(%q, "wb"))
        lock:write(os.time(), " ", %d, "\n")
        lock:close()
        local waited = produce("exited-holder")
        test(waited <= 5, "an exited producer's lock held its consumer for " .. waited .. "s")
    end,
}
]]
        ):format(dir .. "/release", fixtureSlot("exited-holder") .. ".lock", dead)
    )
    -- Sixteen minutes old, which alone made a lock stale, and held by a process
    -- that runs until the case releases it.
    assert(
        os.execute(
            (
                "sh -c 'while [ ! -f %q ]; do sleep 0.2; done' </dev/null >/dev/null 2>&1 & echo $! > %q"
            ):format(dir .. "/release", dir .. "/live.pid")
        ) == 0
    )
    local live = tonumber(DIGITSPATTERN:find((read(dir .. "/live.pid")))?.text)
    write(fixtureSlot("live-holder") .. ".lock", ("%d %d\n"):format(os.time() - 16 * 60, live))

    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q holderfixtest --jobs=1 --json 2>/dev/null"
        ):format(dir, dir .. "/build", RUNNER)
    )
    write(dir .. "/release", "")
    test.eq(invocation.status, 0, "fixture locks were not judged by their holders" .. evidence(invocation))
    local report = decode(output)
    test.eq(report.passed, 2)
    test.eq(io.open(fixtureSlot("live-holder") .. ".lock", "rb"), nil)
    test.eq(io.open(fixtureSlot("exited-holder") .. ".lock", "rb"), nil)
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- A temporary name a case makes into a directory, and fills, goes with the run
-- that handed it out. Only the empty ones used to: a populated project at such a
-- name outlived every run, and runs left some forty thousand of them behind until
-- a fixpoint failed for want of a unique temporary name.
function M.aTemporaryDirectoryACaseFillsIsRemovedWithItsRun()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/tempdirtest.lua",
        [[
return {fillsATemporaryDirectory = function()
    local project = os.tmpname()
    os.remove(project)
    assert(os.execute(("mkdir -p %q"):format(project .. "/src/deeper")) == 0)
    local file = assert(io.open(project .. "/src/deeper/main.nupp", "wb"))
    file:write("print(1)\n")
    file:close()
    local named = assert(io.open("made", "wb"))
    named:write(project)
    named:close()
end}
]]
    )
    local _, invocation = capturedRun(
        ("cd %q && NUPP_TEST_BUILD=%q %q tempdirtest --jobs=1 --json 2>/dev/null"):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(invocation.status, 0, "the case failed" .. evidence(invocation))
    local made = read(dir .. "/made")
    local left = io.open(made .. "/src/deeper/main.nupp", "rb")
    if left then
        left:close()
        os.execute("rm -rf " .. string.format("%q", made))
    end
    test.eq(left, nil, made .. " outlived the run that handed it out")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.exactCasesAreValidatedBeforeHooksOrCasesRun()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/hookselecttest.lua",
        [[
local function mark(name)
    local file = assert(io.open(name, "wb"))
    file:write("ran")
    file:close()
end
return {
    beforeAll = function() mark("before-ran") end,
    present = function() mark("case-ran") end,
    afterAll = function() mark("after-ran") end,
}
]]
    )
    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q --case=hookselecttest/present --case=hookselecttest/missing --jobs=1 2>&1"
        ):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(invocation.status, 2, "a missing exact case had the wrong status" .. evidence(invocation))
    test.matches(output, "no test case named hookselecttest/missing")
    test.eq(io.open(dir .. "/before-ran", "rb"), nil)
    test.eq(io.open(dir .. "/case-ran", "rb"), nil)
    test.eq(io.open(dir .. "/after-ran", "rb"), nil)

    local exactOutput, exact = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q --case=hookselecttest/present --jobs=1 --json 2>/dev/null"
        ):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(exact.status, 0, "a valid exact case failed during load accounting" .. evidence(exact))
    local exactReport = decode(exactOutput)
    test.eq(exactReport.tests[1].id, "hookselecttest/present")
    test(exactReport.suites[1].durationMs >= exactReport.suites[1].loadMs)
    test.eq(read(dir .. "/before-ran"), "ran")
    test.eq(read(dir .. "/case-ran"), "ran")
    test.eq(read(dir .. "/after-ran"), "ran")

    write(dir .. "/tests/invalidnametest.lua", 'return {[""] = function() end}\n')
    local invalidOutput, invalid = capturedRun(
        ("cd %q && NUPP_TEST_BUILD=%q %q invalidnametest --list-cases 2>&1"):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(invalid.status, 1, "an invalid handwritten case name was accepted" .. evidence(invalid))
    test.matches(invalidOutput, "case whose name is not a non%-empty string")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.failureReportRerunsTheWholeSuiteForLifecycleHookFailures()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/hookreruntest.lua",
        [[
return {
    beforeAll = function()
        local allowed = io.open("hook-allowed", "rb")
        if not allowed then error("hook sentinel") end
        allowed:close()
    end,
    caseRunsAfterRepair = function()
        local marker = assert(io.open("case-ran", "wb"))
        marker:write("yes")
        marker:close()
    end,
}
]]
    )
    local failedOutput, failed = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q hookreruntest --jobs=1 --json 2>/dev/null"
        ):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(failed.status, 1, "lifecycle seed failure had the wrong status" .. evidence(failed))
    local failedReport = decode(failedOutput)
    test.eq(failedReport.tests[1].id, "hookreruntest/beforeAll")
    write(dir .. "/failures.json", failedOutput)
    write(dir .. "/hook-allowed", "yes")
    local rerunOutput, rerun = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q --rerun=failures.json --jobs=1 --json 2>/dev/null"
        ):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(rerun.status, 0, "lifecycle rerun failed" .. evidence(rerun))
    local report = decode(rerunOutput)
    test.eq(report.total, 1)
    test.eq(report.tests[1].id, "hookreruntest/caseRunsAfterRepair")
    test.eq(read(dir .. "/case-ran"), "yes")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- A suite that does not load used to end its worker, and with it every suite
-- queued after it: it fails alone, as one `<load>` record a rerun takes whole.
function M.aSuiteThatDoesNotLoadFailsAlone()
    local dir = copiedRunner()
    write(dir .. "/tests/aloadtest.lua", 'error("suite load sentinel")\n')
    write(dir .. "/tests/bafterloadtest.lua", "return {runs = function() end}\n")
    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q aloadtest bafterloadtest --jobs=1 --json 2>/dev/null"
        ):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(invocation.status, 1, "a suite that did not load passed" .. evidence(invocation))
    local report = decode(output)
    test.eq(report.total, 2, "the load failure and the suite after it" .. evidence(invocation))
    test.eq(report.failed, 1)
    local byId = {}
    for _, record in ipairs(report.tests) do
        byId[record.id] = record
    end
    test.eq(byId["aloadtest/<load>"].status, "failed")
    test.matches(byId["aloadtest/<load>"].failure.message, "suite load sentinel")
    test.eq(byId["bafterloadtest/runs"].status, "passed")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.invalidStructuredMetadataFailsOneCaseWithoutBreakingJson()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/metadatatest.lua",
        [[
local test = require("assert")
return {invalid = function()
    local evidence = {probe = "valid"}
    test.suite.requirecapability("runtime.synthetic", true, evidence)
    evidence.callback = function() end
end}
]]
    )
    local output, invocation = capturedRun(
        ("cd %q && NUPP_TEST_BUILD=%q %q metadatatest --jobs=1 --json 2>/dev/null"):format(dir, dir .. "/build", RUNNER)
    )
    test.eq(invocation.status, 1, "invalid metadata did not fail its case" .. evidence(invocation))
    local report = decode(output)
    test.eq(report.failed, 1)
    test.matches(report.tests[1].failure.message, "metadata is not JSON%-compatible")
    test.eq(report.tests[1].capabilities, nil)
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.shellingFailureStaysInsideItsTestOnAProcessWorker()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/shellingtest.lua",
        [[
local M = {}
function M.fails()
    assert(os.execute("exit 7") == 0, "the shell command failed as intended")
end
function M.runsAfterTheFailure()
    local pipe = assert(io.popen("printf survived"))
    assert(pipe:read("*a") == "survived")
    assert(pipe:close())
end
return M
]]
    )
    -- A lone suite runs in the runner's own process, so a second one makes the
    -- run hand the lane to workers.
    write(dir .. "/tests/quietshelltest.lua", 'return {passes = function() assert(os.execute("exit 0") == 0) end}\n')

    local command = (
        "cd %q && NUPP_TEST_BUILD=%q %q shellingtest quietshelltest --lane=shell --jobs=2 --json --timings=0 --no-color 2>/dev/null"
    ):format(dir, dir .. "/build", RUNNER)
    local output, invocation = capturedRun(command)
    local report = decode(output)
    local records = {}
    for _, record in ipairs(report.tests) do
        records[record.id] = record
    end

    test.eq(invocation.status, 1, "the failed test made the run fail" .. evidence(invocation))
    test.eq(#report.shards, 2, "the shelling slices ran on reusable workers")
    test.eq(report.total, 3, "the workers ran every test")
    test.eq(report.failed, 1, "the command failure failed one test")
    test.eq(report.passed, 2, "the worker continued to the next test")
    test.matches(records["shellingtest/fails"].failure.message, "the shell command failed as intended")
    test.eq(records["shellingtest/runsAfterTheFailure"].status, "passed")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.processAndSharedWorkersRunAtTheSameTime()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    local shellMarker = dir .. "/shell-ready"
    local sharedMarker = dir .. "/shared-ready"

    -- Each side waits on the wall clock, and long enough for the other to start. A
    -- worker can take several seconds to boot on a loaded machine. The wait ends when
    -- the marker appears, so the bound costs nothing when the lanes overlap. `os.clock`
    -- is CPU time across every thread of the process, not elapsed time.
    local function suite(marker, other, shell)
        return (
            [=[
local M = {}
function M.meetsTheOtherExecutor()
    %s
    local ready = assert(io.open(%q, "wb"))
    ready:write("ready")
    ready:close()
    local deadline = os.time() + 60
    repeat
        local found = io.open(%q, "rb")
        if found then
            found:close()
            return
        end
    until os.time() >= deadline
    error("the other executor did not start")
end
return M
]=]
        ):format(shell and 'assert(os.execute("exit 0") == 0)' or "", marker, other)
    end

    write(dir .. "/tests/shellingtest.lua", suite(shellMarker, sharedMarker, true))
    write(dir .. "/tests/sharedtest.lua", suite(sharedMarker, shellMarker, false))
    write(
        dir .. "/tests/isolatedtest.lua",
        (
            [=[
local M = {}
if false then require("nupp.workers") end
function M.runsBeforeNuppWorkersStart()
    local started = io.open(%q, "rb")
    assert(started == nil, "the Nupp lane started before the isolated lane finished")
end
return M
]=]
        ):format(sharedMarker)
    )

    local command = (
        "cd %q && NUPP_TEST_BUILD=%q %q shellingtest sharedtest isolatedtest --jobs=2 --json --timings=0 --no-color 2>/dev/null"
    ):format(dir, dir .. "/build", RUNNER)
    local output, invocation = capturedRun(command)
    local report = decode(output)

    test.eq(invocation.status, 0, "the overlapping run succeeded" .. evidence(invocation))
    test.eq(report.total, 3, "all three execution lanes ran")
    test.eq(report.passed, 3, "isolated work ran first and shell work overlapped")
    local workers = {shared = 0, shell = 0, isolated = 0}
    for _, shard in ipairs(report.shards) do
        workers[shard.executionLane] = workers[shard.executionLane] + 1
    end
    test.eq(workers.isolated, 2, "isolated work has both slots before the other queues start")
    test.eq(workers.shared, 1, "a shared worker leaves room for the shell worker")
    test.eq(workers.shell, 1, "the two overlapping queues share the two slots")
    local reportedLanes = {}
    for _, suite in ipairs(report.suites) do
        if suite.executionLane then
            reportedLanes[suite.executionLane] = true
        end
    end
    test(reportedLanes.isolated and reportedLanes.shared and reportedLanes.shell)
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- base-passes: test strength copies the new scheduler in tests/run.lua over the base.
function M.fullQueuesTakeTurnsWithinTheWorkerLimit()
    local dir = copiedRunner()
    local suite = "return {runs = function() %s end}\n"
    for i = 1, 2 do
        write(dir .. "/tests/base" .. i .. "test.lua", suite:format("assert(true)"))
        write(dir .. "/tests/shell" .. i .. "test.lua", suite:format("assert(os.execute ~= nil)"))
    end
    local report = decode(runJson(dir, "--jobs=2 --json --timings=0 --no-color"))
    test.eq(report.passed, 4)
    local lastShared, firstShell = 0, math.huge
    local workers = {shared = 0, shell = 0}
    for _, shard in ipairs(report.shards) do
        workers[shard.executionLane] = workers[shard.executionLane] + 1
        if shard.executionLane == "shared" then
            lastShared = math.max(lastShared, shard.collectedAt)
        else
            firstShell = math.min(firstShell, shard.startedAt)
        end
    end
    test.eq(workers.shared, 2)
    test.eq(workers.shell, 2)
    test(lastShared <= firstShell, "both shared workers finish before two shell workers start")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- base-passes: it tests the runner's own lane restore, which lives in tests/
function M.aLaneKeepsTheHandleRegistriesOfTheModulesItKeeps()
    -- A Nupp lane keeps the modules a piece loaded, so it has to keep the
    -- handle registries they made too: discarding one after the piece that
    -- made it left the next piece's handles unknown to `io.type` and
    -- `io.close`. Three pieces between two workers put two in one worker.
    local dir = copiedRunner()
    local suite = [=[
local M = {}
local public = require("io")
function M.handlesAreKnownInEveryPiece()
    require("io.internal.portablefile")
    assert(rawget(_G, "__nuppFileHandles") ~= nil, "the file handle registry is gone")
    local child = assert(public.popen({os.getenv("NUPP_TEST_SH") or "/bin/sh", "-c", "exit 0"}, "r"))
    test.eq(io.type(child), "file")
    assert(io.close(child))
    test.eq(io.type(child), "closed file")
end
return M
]=]
    for _, name in ipairs({"firstregistrytest", "secondregistrytest", "thirdregistrytest"}) do
        write(dir .. "/tests/" .. name .. ".lua", 'local test = require("assert")\n' .. suite)
    end

    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_TEST_BUILD=%q %q firstregistrytest secondregistrytest thirdregistrytest "
            .. "--jobs=2 --json --timings=0 --no-color 2>/dev/null"
        ):format(dir, dir .. "/build", RUNNER)
    )
    local report = decode(output)
    test.eq(invocation.status, 0, "every piece found its handles" .. evidence(invocation))
    test.eq(report.passed, 3)
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- base-passes: the shared-lane code moves with tests/run.lua.
function M.aSharedProcessKeepsModulesAndTheirPublishedGlobals()
    local dir = copiedRunner()
    local queue = dir .. "/queue"
    assert(os.execute("mkdir -p " .. string.format("%q", queue)) == 0)
    write(dir .. "/tests/lanekept.lua", [[
local M = {loads = 0}
M.output = function() end
_G.print = M.output
return M
]])
    write(
        dir .. "/tests/afirstloadtest.lua",
        [[
return {loadModule = function()
    _G.laneLeakedGlobal = "left behind"
    require("lanekept").loads = 1
end}
]]
    )
    write(
        dir .. "/tests/bsecondloadtest.lua",
        [[
return {checkModule = function()
    local kept = require("lanekept")
    assert(kept.loads == 1, "the module loaded again")
    assert(print == kept.output, "a loaded module's global was reset")
    assert(rawget(_G, "laneLeakedGlobal") == nil, "a suite's global escaped")
end}
]]
    )
    write(queue .. "/order", "afirstloadtest\nbsecondloadtest\n")
    write(queue .. "/piece-1", "afirstloadtest\n")
    write(queue .. "/piece-2", "bsecondloadtest\n")

    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_TEST_SHARED_LANE=1 NUPP_TEST_BUILD=build %q --json --queue=%q 2>/dev/null"
        ):format(dir, RUNNER, queue)
    )
    os.execute("rm -rf " .. string.format("%q", dir))
    test.eq(invocation.status, 0, evidence(invocation))
    test.eq(decode(output).passed, 2, output)
end

function M.aNuppSuiteLoadsCarriedAndCheckedProjectModules()
    local dir = copiedRunner()
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/src")) == 0)
    write(dir .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(
        dir .. "/src/createvalue.lua",
        [[
return function()
    local source = assert(io.open("src/typedvalue.nupp", "wb"))
    source:write("module typedvalue\nexport const value: integer = missingRuntimeProjectValue\n")
    source:close()
    local valid = assert(io.open("src/goodvalue.nupp", "wb"))
    valid:write("module goodvalue\nexport const value: integer = 42\n")
    valid:close()
end
]]
    )
    write(
        dir .. "/tests/carriedtest.nupp",
        [[
local function loadsEvents(): nil
    local name = "ev" .. "ents"
    local loaded = require(name) as any
    assert(loaded.MessageBus ~= nil)
end
local function refusesAnUncheckedProjectModule(): nil
    local create = require("createvalue") as any
    create()
    local valid = "good" .. "value"
    assert((require(valid) as any).value == 42)
    local name = "typed" .. "value"
    local ok, problem = pcall(function(): any
        return require(name)
    end)
    assert(not ok, "require accepted an invalid project module")
    assert(tostring(problem):find("missingRuntimeProjectValue", 1, true), tostring(problem))
end
return {loadsEvents = loadsEvents, refusesAnUncheckedProjectModule = refusesAnUncheckedProjectModule}
]]
    )
    local output, invocation = capturedRun(("cd %q && %s test --json 2>/dev/null"):format(dir, NUPP))
    os.execute("rm -rf " .. string.format("%q", dir))
    test.eq(invocation.status, 0, evidence(invocation))
    test.eq(decode(output).passed, 2, output)
end

function M.nestedRunnerTemporaryNamesStayProcessDistinct()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/tempnametest.lua",
        [[
return {names = function()
    local name = os.tmpname()
    local output = assert(io.open(assert(os.getenv("NUPP_TEST_TEMP_OUTPUT")), "wb"))
    output:write(name)
    output:close()
end}
]]
    )

    local cache = dir .. "/shard-7"

    local function invoke(output)
        local command = (
            "cd %q && NUPP_TEST_TEMP_OUTPUT=%q NUPP_CACHE_DIR=%q NUPP_TEST_BUILD=%q "
            .. "%q tempnametest --jobs=1 --json 2>/dev/null"
        ):format(dir, output, cache, dir .. "/build", RUNNER)
        local document, invocation = capturedRun(command)
        test.eq(invocation.status, 0, "the nested runner succeeded" .. evidence(invocation))
        test.eq(decode(document).passed, 1)
    end

    local first = dir .. "/first-name"
    local second = dir .. "/second-name"
    invoke(first)
    invoke(second)
    test(read(first) ~= read(second), "separate runner processes reserve distinct temporary names")
    test.eq(io.open(read(first), "rb"), nil, "a runner removes unused temporary reservations on exit")
    test.eq(io.open(read(second), "rb"), nil, "each runner cleans its own temporary reservations")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- Two small suites in a copied runner, of one case and two.
local function twoSuites()
    local dir = copiedRunner()
    write(dir .. "/tests/onecasetest.lua", "return {only = function() end}\n")
    write(dir .. "/tests/twocasetest.lua", "return {first = function() end, second = function() end}\n")

    return dir
end

function M.namingSeveralSuitesRunsEveryOneOfThem()
    -- Each name used to overwrite the one before it, so `nupp test a b` ran only `b`
    -- and reported a count that looked like an answer.
    local dir = twoSuites()
    test.matches(run(dir, "onecasetest twocasetest --jobs=1 --timings=0"), "3 tests, 3 passed")
    test.matches(run(dir, "twocasetest onecasetest --jobs=1 --timings=0"), "3 tests, 3 passed")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.aNameMatchingNoSuiteIsAFailure()
    -- Discovering nothing and reporting it green is the shape of this that hurts:
    -- a typo in a suite name reads exactly like a suite that passed.
    local out, missing = runRepositoryRunner("nosuchsuitetest --timings=0")
    test.matches(out, "no tests were discovered")
    test.eq(missing.status, 1, "discovering nothing exits unsuccessfully" .. evidence(missing))
end

-- A report fed to --rerun is read by a later runner than the one that wrote it.
-- One of another schema version is refused, naming both, rather than read as
-- though its records meant what this runner's do.
function M.aRerunRefusesAReportOfAnotherSchemaVersion()
    local path = os.tmpname()
    for _, case in ipairs({
        {'"schemaVersion":0,', "is a test report of schema version 0"},
        {"", "has no schema version"},
    }) do
        write(
            path,
            "{" .. case[1] .. '"tests":[{"id":"reruntest/fails","suite":"reruntest","name":"fails","status":"failed"}]}'
        )
        local output, invocation = runRepositoryRunner(("--rerun=%s --timings=0"):format(path))
        test.eq(invocation.status, 2, "a report of another schema version was rerun" .. evidence(invocation))
        test.matches(output, case[2])
        test.matches(output, "this runner reads schema version 1")
    end
    os.remove(path)
end

function M.unknownRunnerOptionIsRejectedBeforeDiscovery()
    local output, invocation = runRepositoryRunner(
        "--exact=simdobligationtest/nativeMatrixEvidenceMigratesIntoCompactObligations --timings=0"
    )
    test.eq(invocation.status, 2, "an unknown runner option exits with usage status" .. evidence(invocation))
    test.matches(
        output,
        "unknown test option: %-%-exact=simdobligationtest/nativeMatrixEvidenceMigratesIntoCompactObligations"
    )
    test.eq(output:index("suites across"), nil, "an unknown option does not start the suite")
end

-- base-passes: test strength copies the new lane rules in tests/run.lua over the base.
function M.processStateSuitesUseTheFreshProcessLane()
    local suites = "fixedwidthtest pegraphstagetest hostfacadestest pathtest"
    local isolated, isolatedRun = runRepositoryRunner(suites .. " --scope=all --lane=isolated --list-suites")
    test.eq(isolatedRun.status, 0, "isolated lane listing failed" .. evidence(isolatedRun))
    test.matches(isolated, "fixedwidthtest")
    test.matches(isolated, "pegraphstagetest")
    test.matches(isolated, "hostfacadestest")
    test.matches(isolated, "pathtest")

    local shell, shellRun = runRepositoryRunner("fixedwidthtest --lane=shell --list-suites")
    test.eq(shellRun.status, 0, "shell lane listing failed" .. evidence(shellRun))
    test.eq(shell:index("fixedwidthtest"), nil, "fixed-width runtime checks do not reuse a shell process")
end

function M.caseSlicesDetermineShellWorkerCount()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/shellingtest.lua",
        [[
local M = {}
function M.alpha() assert(os.execute("exit 0") == 0) end
function M.beta() assert(os.execute("exit 0") == 0) end
function M.gamma() assert(os.execute("exit 0") == 0) end
function M.delta() assert(os.execute("exit 0") == 0) end
return M
]]
    )
    -- A lone suite runs in the runner's own process, so a cheap second one makes
    -- the run hand the lane to workers.
    write(dir .. "/tests/quickshelltest.lua", 'return {quick = function() assert(os.execute("exit 0") == 0) end}\n')
    write(
        dir .. "/build/.nupp-test-times.json",
        [[
{"suites":{"shellingtest":4000,"quickshelltest":10},
 "cases":{"shellingtest":{"alpha":1000,"beta":1000,"gamma":1000,"delta":1000},"quickshelltest":{"quick":10}}}
]]
    )
    local command = (
        "cd %q && NUPP_TEST_BUILD=%q %q shellingtest quickshelltest --lane=shell --jobs=8 --timings=0 --no-color 2>&1"
    ):format(dir, dir .. "/build", RUNNER)
    local output, invocation = capturedRun(command)
    test.eq(invocation.status, 0, "the sliced shell suite succeeded" .. evidence(invocation))
    -- Each heavy case is a slice of its own: five workers for two suites, fewer
    -- than the eight allowed.
    test.matches(output, "2 shell suites across 5 process workers")
    test.matches(output, "5 tests, 5 passed")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.oneMeasuredIsolatedSuiteFillsItsWorkers()
    local dir = copiedRunner()
    write(
        dir .. "/tests/bundletest.lua",
        [[
return {alpha = function() end, beta = function() end, gamma = function() end, delta = function() end}
]]
    )
    write(
        dir .. "/build/.nupp-test-times.json",
        [[
{"suites":{"bundletest":4000},"cases":{"bundletest":{"alpha":1000,"beta":1000,"gamma":1000,"delta":1000}}}
]]
    )

    local parallel = decode(runJson(dir, "bundletest --lane=isolated --jobs=4 --json"))
    test.eq(#parallel.shards, 4, "the four cases can run on four process workers")
    test.eq(parallel.passed, 4)
    local seen = {}
    for _, record in ipairs(parallel.tests) do
        test.eq(seen[record.id], nil, "each case ran once")
        seen[record.id] = true
    end

    local serial = decode(runJson(dir, "bundletest --lane=isolated --jobs=1 --json"))
    test.eq(#serial.shards, 0, "one job stays serial")
    test.eq(serial.passed, 4)
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.runnerColorsOnlyWhenAskedDownAPipe()
    local dir = twoSuites()
    local colored = run(dir, "onecasetest --jobs=1 --timings=0 --color=always")
    test(colored:has("\0027["), "--color=always paints runner output: " .. colored)

    local plain = run(dir, "onecasetest --jobs=1 --timings=0 --no-color")
    test.eq(plain:index("\0027["), nil, "--no-color keeps redirected runner output plain: " .. plain)
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- A runner's progress descriptor belongs to that runner process. A nested runner
-- a case starts must not inherit it, or its marks escape the case's capture and
-- land in the outer progress line.
function M.nestedRunnersDoNotInheritTheProgressDescriptor()
    local dir = copiedRunner()
    write(dir .. "/tests/innertest.lua", [[
local M = {}
function M.passes() end
return M
]])
    write(
        dir .. "/tests/outertest.lua",
        (
            [=[
local M = {}
function M.capturesNestedProgress()
   local pipe = assert(io.popen(%q))
   local output = pipe:read("*a")
   pipe:close()
   assert(output:find(".\n\n1 tests", 1, true),
      "nested progress escaped its capture: " .. output)
end
return M
]=]
        ):format(("cd %q && %q innertest --jobs=1 --no-color 2>&1"):format(dir, RUNNER))
    )

    local output = dir .. "/output"
    local progress = dir .. "/progress"
    local status = os.execute(
        (
            "cd %q && NUPP_TEST_BUILD=%q NUPP_TEST_PROGRESS_FD=9 %q outertest --jobs=1 --no-color 9>%q >%q 2>&1"
        ):format(dir, dir .. "/build", RUNNER, progress, output)
    )
    local result = read(output)
    test(status == 0, "the outer runner failed after launching its nested runner: " .. result)
    test.matches(result, "1 tests, 1 passed, 0 skipped, 0 failed")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.hidesPassingOutputUnlessVerbose()
    local dir = copiedRunner()
    write(
        dir .. "/tests/noisytest.lua",
        [[
local M = {}
function M.writesToBothStreams()
   io.stdout:write("ordinary output\n")
   io.stderr:write("diagnostic output\n")
end
return M
]]
    )
    write(
        dir .. "/tests/failuretest.lua",
        [[
local M = {}
function M.writesBeforeFailing()
   io.stdout:write("failing stdout\n")
   io.stderr:write("failing stderr\n")
   error("the intended failure")
end
function M.failsWithoutAPosition()
   error("positionless failure", 0)
end
return M
]]
    )

    -- This case is about captured output, not the runner's own worker fan-out.
    -- Keep its copied runner in one process so the Windows test does not nest a
    -- second MSYS/native subprocess boundary inside the matrix's serial run.
    local plain = run(dir, "--jobs=1")
    test.eq(plain:index("ordinary output"), nil, "passing stdout stays hidden")
    test.eq(plain:index("diagnostic output"), nil, "passing stderr stays hidden")
    test.matches(plain, "Output from failuretest / writesBeforeFailing")
    test.matches(plain, "failing stdout")
    test.matches(plain, "failing stderr")
    test.matches(plain, "failuretest%.lua:%d+: the intended failure")
    test.matches(plain, "failuretest%.lua:%d+ %(case definition%): positionless failure")
    test.matches(plain, "stdout:\n      failing stdout")
    test.matches(plain, "stderr:\n      failing stderr")

    local verbose = run(dir, "--jobs=1 --verbose")
    test.matches(verbose, "ordinary output")
    test.matches(verbose, "diagnostic output")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- The second suite cannot finish until it sees the first suite's failure on
-- stderr. Checking the final report alone would pass even if diagnostics stayed
-- hidden behind a slow worker's final JSON pipe.
function M.reportsFailuresBeforeTheNextSuiteFinishes()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    local errors = dir .. "/failures.log"
    local failure = [[
return {fails = function()
    io.stdout:write("captured failure output\n")
    error("the intended live failure")
end}
]]
    local observer = (
        [=[
return {observesFailure = function()
    local deadline = os.time() + 60
    repeat
        local file = io.open(%q, "rb")
        local text = file and file:read("*a") or ""
        if file then file:close() end
        if text:find("aearlytest / fails", 1, true)
            and text:find("the intended live failure", 1, true)
            and text:find("captured failure output", 1, true) then
            return
        end
    until os.time() >= deadline
    error("the earlier suite's failure stayed hidden")
end}
]=]
    ):format(errors)
    -- Exercise serial runs, reusable shell workers, and fresh isolated children.
    -- The observer waits for another worker's diagnostic.
    local selections = {
        {args = "--jobs=1", marker = "", json = false},
        {args = "--jobs=1 --json", marker = "", json = true},
        {args = "--jobs=2 --json", marker = '-- os.execute("true")\n', json = true},
        {args = "--jobs=2 --json", marker = '-- require("io.internal.process")\n', json = true},
    }
    for _, selection in ipairs(selections) do
        write(dir .. "/tests/aearlytest.lua", selection.marker .. failure)
        write(dir .. "/tests/zwaittest.lua", selection.marker .. observer)
        -- The suite costs put the observer first, so both workers start at once.
        -- The case costs keep each one-case suite whole: without them the planner
        -- slices both by cost alone, and in the isolated lane every empty slice is
        -- a fresh process the failing case queues behind. On a loaded runner, two
        -- of those outlasted the observer.
        write(
            dir .. "/build/.nupp-test-times.json",
            [[
{"version":2,"suites":{"zwaittest":2000,"aearlytest":1000},
"cases":{"zwaittest":{"observesFailure":2000},"aearlytest":{"fails":1000}}}
]]
        )
        local outputPath = dir .. "/report.out"
        local command = (
            "cd %q && NUPP_TEST_BUILD=%q %q %s >%q 2>%q"
        ):format(dir, dir .. "/build", RUNNER, selection.args, outputPath, errors)
        os.execute(command)
        local output = read(outputPath)
        local diagnostics = read(errors)
        test.matches(diagnostics, "aearlytest / fails")
        test.matches(diagnostics, "the intended live failure")
        test.matches(diagnostics, "captured failure output")
        test.eq(diagnostics:index("the earlier suite's failure stayed hidden"), nil, diagnostics)
        if selection.json then
            local report = decode(output)
            test.eq(report.total, 2)
            test.eq(report.failed, 1, diagnostics)
            test.eq(report.passed, 1, diagnostics)
            if selection.args:has("jobs=2") then
                test.eq(#report.shards, 2)
            end
        else
            test.matches(output, "2 tests, 1 passed, 0 skipped, 1 failed")
        end
    end
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.internalNuppSuitesKeepTheirPackageNamespace()
    local dir = copiedRunner()
    local fs = require("nupp.compiler.fs")
    assert(fs.mkdir(dir .. "/src/nupp"))
    assert(fs.mkdir(dir .. "/tests/nupp/test"))
    write(dir .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(dir .. "/src/nupp/fixture.nupp", '@!internal\nmodule nupp.fixture\nexport const answer: integer = 42\n')
    write(
        dir .. "/tests/nupp/test/ownedtest.nupp",
        [[
local implementation = require("nupp.fixture")
local M = {}
function M.readsPrivateModule(): nil
    assert(implementation.answer == 42)
end
return M
]]
    )
    local output, invocation = capturedRun(
        ("cd %q && %s run tests/run.lua ownedtest --jobs=1 --json 2>/dev/null"):format(dir, NUPP)
    )
    test.eq(invocation.status, 0, evidence(invocation))
    local report = decode(output)
    test.eq(report.total, 1)
    test.eq(report.passed, 1)
    test.eq(report.tests[1].id, "ownedtest/readsPrivateModule")
    write(
        dir .. "/tests/publictest.nupp",
        [[
local implementation = require("nupp.fixture")
return {refused = function(): nil assert(implementation.answer == 42) end}
]]
    )
    local refused, refusal = capturedRun(("cd %q && %s run tests/run.lua publictest --jobs=1 2>&1"):format(dir, NUPP))
    test(refusal.status ~= 0, evidence(refusal))
    test.matches(refused, "internal to package namespace")
    os.remove(dir, true)
end

-- Where the time went, which is the report a person asking why the suite takes
-- as long as it does is looking for. A suite costs more than its cases: this one
-- sleeps in `beforeAll`, so a report that only added the cases up would say the
-- suite was free.
function M.reportsWhereTheTimeWent()
    local dir = copiedRunner()
    write(
        dir .. "/tests/slowtest.lua",
        [[
local M = {}
local function spin(seconds)
   local until_ = os.clock() + seconds
   while os.clock() < until_ do end
end
function M.beforeAll() spin(0.05) end
function M.quick() end
function M.slow() spin(0.5) end
for index = 1, 16 do
   M["captured" .. index] = function()
      io.stdout:write("passing captured stdout\n")
      io.stderr:write("passing captured stderr\n")
   end
end
return M
]]
    )

    local output = run(dir, "--jobs=1")
    test.eq(output:index("passing captured stdout"), nil, "repeated passing stdout stays captured")
    test.eq(output:index("passing captured stderr"), nil, "repeated passing stderr stays captured")
    test.matches(output, "slowest suites")
    test.matches(output, "slowest tests")
    test.matches(output, "slowtest%s+%d+%.?%d*m?s")
    test.matches(output, "slowtest / slow")

    -- The same run as data, where the suite's own cost is separable from its
    -- cases' rather than only rendered.
    local decoded = decode(runJson(dir, "--jobs=1 --json"))
    test.eq(#decoded.suites, 1, "one suite record")
    local record = decoded.suites[1]
    test.eq(record.suite, "slowtest")
    test.eq(record.tests, 18)
    -- The slowest case is the one the run measured slowest. On a loaded host a
    -- captured case can outlast `slow`'s half second, so the record is checked
    -- against the run's own case times, not against a name.
    local slowest, slowestMs, slowMs = nil, -1, nil
    for _, case in ipairs(decoded.tests) do
        if case.suite == "slowtest" then
            if case.durationMs > slowestMs then
                slowest, slowestMs = case.name, case.durationMs
            end
            if case.name == "slow" then
                slowMs = case.durationMs
            end
        end
    end
    test.eq(record.slowestCase, slowest)
    -- `spin` times itself with `os.clock`, a different clock from the
    -- runner's; on Windows the two disagree by a few milliseconds, so this
    -- asks only that most of the half second lands in the case.
    test(slowMs ~= nil and slowMs >= 250, "slow's spin is measured with its case")
    test(record.hooksMs >= 25, "beforeAll is measured with the suite")
    test(
        record.durationMs >= record.casesMs + record.hooksMs - 1,
        "the suite is at least what its cases and hooks cost"
    )

    -- Asked for none, and the report is gone; the run still measured it.
    local quiet = run(dir, "--jobs=1 --timings=0")
    test.eq(quiet:index("slowest suites"), nil, "--timings=0 asks for no report")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- Slices are packed by what a case last cost, not by where it sits in the list.
-- One heavy case among cheap ones belongs on its own: the alternative is a slice
-- that carries it plus a share of the rest, which is the run's floor plus extra.
function M.slicesASuiteByWhatItsCasesCost()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/slicedtest.lua",
        [[
local M = {}
function M.heavy() end
function M.alpha() end
function M.beta() end
function M.gamma() end
return M
]]
    )
    write(
        dir .. "/build/.nupp-test-times.json",
        [[
{"suites":{"slicedtest":1030},
 "cases":{"slicedtest":{"heavy":1000,"alpha":10,"beta":10,"gamma":10}}}
]]
    )

    local first = decode(runJson(dir, "--json --shard=slicedtest#0/2"))
    local second = decode(runJson(dir, "--json --shard=slicedtest#1/2"))
    test.eq(#first.tests, 1, "the heavy case is a slice on its own")
    test.eq(first.tests[1].name, "heavy")
    test.eq(#second.tests, 3, "the cheap cases share the other slice")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- Who runs what is decided while the run is happening. Two workers pointed at one
-- queue divide it between them and neither runs a piece twice, which is what makes
-- an estimate that was wrong cost the difference rather than the whole imbalance.
function M.workersDivideAQueueBetweenThem()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests/nested")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/queue")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    for _, name in ipairs({"alpha", "beta", "gamma", "delta"}) do
        write(
            ("%s/tests/nested/%stest.lua"):format(dir, name),
            ("local M = {}\nfunction M.only%s() end\nreturn M\n"):format(name)
        )
    end
    local order = {"alphatest", "betatest", "gammatest", "deltatest"}
    write(dir .. "/queue/order", table.concat(order, "\n") .. "\n")
    for index, spec in ipairs(order) do
        write(("%s/queue/piece-%d"):format(dir, index), spec .. "\n")
    end

    local seen, ran = {}, 0
    for _ = 1, 2 do
        local report = decode(runJson(dir, "--json --queue=" .. dir .. "/queue"))
        for _, spec in ipairs(report.claimed or {}) do
            test.eq(seen[spec], nil, spec .. " was claimed twice")
            seen[spec] = true
        end
        ran = ran + report.total
    end
    test.eq(ran, 4, "every piece ran exactly once")
    for _, spec in ipairs(order) do
        assert(seen[spec], spec .. " was never claimed")
    end
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.processQueueRestoresModuleGlobalsBetweenPieces()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests/templater")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/queue")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))
    -- Modules that publish themselves as globals and read each other through
    -- them at call time, as Lua 5.1's `module` makes them: a piece that kept the
    -- loaded modules but lost the globals would call into a nil.
    write(
        dir .. "/tests/templater/fill.lua",
        [[
templater_fill = {}
function templater_fill.render() return "ready" end
return templater_fill
]]
    )
    write(
        dir .. "/tests/templater.lua",
        [[
require("templater.fill")
templater = {}
function templater.fill() return templater_fill.render() end
return templater
]]
    )
    for index, name in ipairs({"alphatest", "betatest"}) do
        write(
            dir .. "/tests/" .. name .. ".lua",
            [[
local M = {}
function M.renders()
    assert(require("templater").fill() == "ready")
end
return M
]]
        )
        write(("%s/queue/piece-%d"):format(dir, index), name .. "\n")
    end
    write(dir .. "/queue/order", "alphatest\nbetatest\n")
    local output = runJson(dir, "--json --queue=" .. dir .. "/queue")
    local report = decode(output)
    test.eq(report.total, 2, "both queue pieces ran")
    test.eq(report.passed, 2, output)
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- The queue hands one process several suites in turn, so what a piece leaves
-- behind is what the next piece starts from. Every shape of leak that has
-- actually cost a run is listed here: a module identity swapped for a decoy
-- (which is how the runner's own report decoder was once replaced), a module
-- loaded for the first time, a global invented, a global overwritten, and a
-- loader injected. Deterministic by construction -- the order file fixes which
-- piece runs first -- so this either holds or it does not, whatever the machine
-- is doing.
function M.processQueueLeavesNoPieceStateForTheNextOne()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/queue")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(dir .. "/tests/lanevictim.lua", "return {loadedBy = \"the first piece\"}\n")
    write(
        dir .. "/tests/adirtiestest.lua",
        [[
local M = {}
function M.leavesEveryShapeOfStateBehind()
    _G.laneLeakedGlobal = "left behind"
    _G._VERSION = "contaminated"
    package.preload["lane.injected"] = function() return {} end
    package.loaded["lane.hijacked"] = {"a decoy nothing ever loaded"}
    assert(require("lanevictim").loadedBy == "the first piece")
end
return M
]]
    )
    write(
        dir .. "/tests/bcleantest.lua",
        [[
local M = {}
function M.startsFromTheProcessTheRunnerBeganWith()
    assert(rawget(_G, "laneLeakedGlobal") == nil, "a global the previous piece invented")
    assert(_VERSION ~= "contaminated", "a global the previous piece overwrote")
    assert(package.preload["lane.injected"] == nil, "a loader the previous piece injected")
    assert(package.loaded["lane.hijacked"] == nil, "a module table the previous piece invented")
    assert(package.loaded["lanevictim"] == nil, "a module the previous piece loaded")
end
return M
]]
    )
    write(dir .. "/queue/order", "adirtiestest\nbcleantest\n")
    write(dir .. "/queue/piece-1", "adirtiestest\n")
    write(dir .. "/queue/piece-2", "bcleantest\n")
    local output = runJson(dir, "--json --queue=" .. dir .. "/queue")
    local report = decode(output)
    test.eq(report.total, 2, "both queue pieces ran" .. "\n" .. output)
    test.eq(report.passed, 2, output)
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.isolatedQueuePiecesRunInFreshProcesses()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(
        dir .. "/tests/isolationmutatortest.lua",
        [[
return {mutatesNestedProcessState = function()
    math.__nupp_runner_isolation_probe = true
    rawset(_G, "__nupp_runner_top_level_probe", true)
    local cache = assert(os.getenv("NUPP_CACHE_DIR"), "the supervisor did not provide its lane cache")
    local marker = assert(io.open("lane-cache", "wb"))
    marker:write(cache)
    marker:close()
end}
]]
    )
    write(
        dir .. "/tests/isolationobservetest.lua",
        [[
return {seesFreshProcessState = function()
    assert(math.__nupp_runner_isolation_probe == nil, "nested global table state crossed an isolated queue piece")
    assert(rawget(_G, "__nupp_runner_top_level_probe") == nil, "top-level state crossed an isolated queue piece")
    local marker = assert(io.open("lane-cache", "rb"))
    local cache = marker:read("*a")
    marker:close()
    assert(cache == os.getenv("NUPP_CACHE_DIR"), "fresh pieces did not inherit the supervisor's lane cache")
    if false then rawset(_G, "classification-only", true) end
end}
]]
    )
    -- The isolated lane's supervisor, started as a run hands it its queue: it
    -- claims each piece in turn and runs it in a process of its own. Run with
    -- `--jobs=1` instead, the VM runner keeps both suites in its own process.
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/queue")) == 0)
    write(dir .. "/queue/order", "isolationmutatortest\nisolationobservetest\n")
    write(dir .. "/queue/piece-1", "isolationmutatortest\n")
    write(dir .. "/queue/piece-2", "isolationobservetest\n")
    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_CACHE_DIR=%q NUPP_TEST_FRESH_QUEUE_PIECES=1 NUPP_TEST_BUILD=%q %q --json --queue=%q 2>/dev/null"
        ):format(dir, dir .. "/shard-1", dir .. "/build", RUNNER, dir .. "/queue")
    )
    test.eq(invocation.status, 0, "isolated queue pieces shared process state" .. evidence(invocation))
    local report = decode(output)
    test.eq(report.total, 2, "the supervisor aggregated both child reports")
    test.eq(report.passed, 2)
    test.eq(#report.claimed, 2, "the supervisor dynamically claimed both pieces")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- One word to the shell, whatever it holds: nothing in it is expanded.
local function shellWord(text)
    return "'" .. text:replace("'", "'\\''") .. "'"
end

-- A copied runner in a temporary directory, with one suite in it and a second
-- that passes. A lone process-isolated suite runs in the runner's own process;
-- two are handed to workers, which is the path under test.
local function runnerProject(suite, source)
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/tests")) == 0)
    assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/build")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))

    write(dir .. "/tests/" .. suite .. ".lua", source)
    write(dir .. "/tests/quiettest.lua", '-- require("io.internal.process")\nreturn {passes = function() end}\n')

    return dir
end

-- A case that starts a process which ignores being asked to stop, and outlives
-- the case. The suite names the process module so it runs in the isolated lane,
-- where each piece is a worker process of its own.
local LINGERING = [[
-- require("io.internal.process")
local function linger()
    assert(os.execute(
        "sh -c 'trap \"\" HUP INT TERM; echo $$ > lingering.tmp; mv lingering.tmp lingering.pid;"
        .. " while :; do sleep 1; done' </dev/null >/dev/null 2>&1 &"
    ) == 0)
    for _ = 1, 600 do
        local file = io.open("lingering.pid", "rb")
        if file then
            file:close()
            return
        end
        os.execute("sleep 0.1")
    end
    error("the lingering process never started")
end
]]

local function lingeringPid(dir)
    local file = io.open(dir .. "/lingering.pid", "rb")
    if not file then
        return nil
    end
    local pid = tonumber(DIGITSPATTERN:find((file:read("*a")))?.text)
    file:close()

    return pid
end

local function alive(pid)
    return os.execute(("kill -0 %d 2>/dev/null"):format(pid)) == 0
end

local function awaitExit(pid, seconds)
    for _ = 1, seconds * 10 do
        if not alive(pid) then
            return true
        end
        os.execute("sleep 0.1")
    end

    return not alive(pid)
end

-- Whatever a case leaves running ends with the worker that ran it. Such a
-- process used to outlive the whole run: two of them spun at a full core each
-- for days, and one holding a worker's output would have kept the runner
-- waiting for a report forever.
function M.aProcessACaseLeavesRunningEndsWithItsWorker()
    if package.config:sub(1, 1) == "\\" then
        return test.suite.skip("process groups are POSIX")
    end
    local dir = runnerProject("lingertest", LINGERING .. [[
return {leavesAProcessRunning = linger}
]])
    -- An outer coverage run leaves its protocol variable in the environment.
    -- This ordinary nested runner must still isolate the suite.
    local output, invocation = capturedRun(
        (
            "cd %q && NUPP_COVERAGE_FILE=%q NUPP_TEST_BUILD=%q %q lingertest quiettest --lane=isolated --jobs=1 --json 2>/dev/null"
        ):format(dir, dir .. "/inherited-coverage.json", dir .. "/build", RUNNER)
    )
    local pid = lingeringPid(dir)
    local ended = pid ~= nil and awaitExit(pid, 3)
    if pid then
        os.execute(("kill -KILL %d 2>/dev/null"):format(pid))
    end
    test.eq(invocation.status, 0, "the lingering case failed" .. evidence(invocation))
    test.eq(decode(output).passed, 2)
    test(pid, "the case never reported its process")
    test(ended, "pid " .. tostring(pid) .. " outlived the worker whose case started it")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- And when the runner itself is killed on its own -- as a timeout wrapper does,
-- leaving its workers with nobody to report to -- they end, and what their cases
-- started ends with them.
function M.workersEndWhenTheirRunnerIsKilled()
    if package.config:sub(1, 1) == "\\" then
        return test.suite.skip("process groups are POSIX")
    end
    local dir = runnerProject(
        "stucktest",
        LINGERING .. [[
return {staysBusy = function()
    linger()
    os.execute("sleep 300")
end}
]]
    )
    -- Started from a shell that stays to wait on it, as a command would: a runner
    -- whose parent has gone ends by itself, which is the next case.
    assert(
        os.execute(
            (
                "cd %q && sh -c %s </dev/null >/dev/null 2>&1 &"
            ):format(
                dir,
                shellWord(
                    (
                        "NUPP_TEST_BUILD=%q %q stucktest quiettest --lane=isolated --jobs=1 --json & echo $! > runner.pid; wait"
                    ):format(dir .. "/build", RUNNER)
                )
            )
        ) == 0
    )
    for _ = 1, 100 do
        local file = io.open(dir .. "/runner.pid", "rb")
        if file then
            file:close()
            break
        end
        os.execute("sleep 0.1")
    end
    local runner = tonumber(DIGITSPATTERN:find((read(dir .. "/runner.pid")))?.text)
    local pid
    for _ = 1, 1200 do
        pid = lingeringPid(dir)
        if pid or not alive(runner) then
            break
        end
        os.execute("sleep 0.1")
    end
    os.execute(("kill -KILL %d 2>/dev/null"):format(runner))
    local ended = pid ~= nil and awaitExit(pid, 30)
    if pid then
        os.execute(("kill -KILL %d 2>/dev/null"):format(pid))
    end
    test(pid, "the case never reported its process")
    test(ended, "pid " .. tostring(pid) .. " outlived the runner that was killed")
    os.execute("rm -rf " .. string.format("%q", dir))
end

-- A lone suite runs in the runner's own process, with no worker to end what its
-- cases leave behind. When the command that started the runner is killed on its
-- own -- `nupp test` under a wrapper that times out and kills only it -- the
-- runner used to go on, and one spun for a day and a half. It now leads a
-- process group of its own and ends it once its starter is gone: the shell that
-- started it directly, or the command it was told to watch, which may have a
-- shell of its own between the two.
function M.aRunnerEndsWhatItStartedWhenItsCommandIsKilled()
    if package.config:sub(1, 1) == "\\" then
        return test.suite.skip("process groups are POSIX")
    end
    for _, shape in ipairs({"parent", "named"}) do
        local dir = runnerProject(
            "lonetest",
            LINGERING .. [[
return {staysBusy = function()
    linger()
    os.execute("sleep 300")
end}
]]
        )
        local runner = ("NUPP_TEST_BUILD=%q %q lonetest --jobs=1 --json; :"):format(dir .. "/build", RUNNER)
        -- The command: a shell that waits on the runner, or one that names itself
        -- and waits on another shell that waits on the runner.
        local command = shape == "parent" and runner or ("NUPP_TEST_WATCH_PID=$$ sh -c %s; :"):format(shellWord(runner))
        assert(
            os.execute(
                (
                    "cd %q && { sh -c %s </dev/null >/dev/null 2>&1 & echo $! > command.pid; }"
                ):format(dir, shellWord(command))
            ) == 0
        )
        local started = tonumber(DIGITSPATTERN:find((read(dir .. "/command.pid")))?.text)
        local pid
        for _ = 1, 1200 do
            pid = lingeringPid(dir)
            if pid or not alive(started) then
                break
            end
            os.execute("sleep 0.1")
        end
        os.execute(("kill -KILL %d 2>/dev/null"):format(started))
        local ended = pid ~= nil and awaitExit(pid, 30)
        if pid then
            os.execute(("kill -KILL %d 2>/dev/null"):format(pid))
        end
        os.execute("pkill -KILL -f " .. string.format("%q", dir) .. " 2>/dev/null")
        test(pid, shape .. ": the case never reported its process")
        test(ended, shape .. ": pid " .. tostring(pid) .. " outlived the command that started its runner")
        os.execute("rm -rf " .. string.format("%q", dir))
    end
end

-- Hooks run in order around every case, and teardown still runs when a case, a
-- per-case hook or the suite's own setup fails. One run of four suites, each
-- tracing what it ran to a file of its own.
function M.runsLifecycleHooksAndTheirTeardowns()
    local dir = copiedRunner()
    local suites = {
        lifecycletest = [[
function M.beforeAll() mark("beforeAll") end
function M.beforeEach() mark("beforeEach") end
function M.alpha() mark("alpha") end
function M.beta() mark("beta") end
function M.afterEach() mark("afterEach") end
function M.afterAll() mark("afterAll") end
]],
        cleanupfailtest = [[
function M.beforeAll() mark("beforeAll") end
function M.beforeEach() mark("beforeEach") end
function M.fails() mark("test"); error("case failure") end
function M.afterEach() mark("afterEach"); error("cleanup failure") end
function M.afterAll() mark("afterAll") end
]],
        setupcasefailtest = [[
function M.beforeEach() mark("beforeEach"); error("case setup failure") end
function M.shouldNotRun() mark("test") end
function M.afterEach() mark("afterEach") end
function M.afterAll() mark("afterAll") end
]],
        setupfailtest = [[
function M.beforeAll() mark("beforeAll"); error("setup failure") end
function M.shouldNotRun() mark("test") end
function M.afterAll() mark("afterAll") end
]],
    }
    for name, body in pairs(suites) do
        write(
            ("%s/tests/%s.lua"):format(dir, name),
            (
                [[
local M = {}
local function mark(name)
   local f = assert(io.open(%q, "ab"))
   f:write(name, "\n")
   f:close()
end
]]
            ):format(dir .. "/" .. name .. ".trace") .. body .. "return M\n"
        )
    end

    local output = run(dir, "--jobs=1 --timings=0")
    test.eq(output:index("lifecycletest /"), nil, "the suite whose hooks pass has no failure: " .. output)

    local function trace(name)
        return read(dir .. "/" .. name .. ".trace")
    end

    test.eq(
        trace("lifecycletest"),
        table.concat(
            {"beforeAll", "beforeEach", "alpha", "afterEach", "beforeEach", "beta", "afterEach", "afterAll", "",},
            "\n"
        )
    )
    test.matches(output, "case failure")
    test.matches(output, "afterEach failed: .-cleanup failure")
    test.eq(trace("cleanupfailtest"), "beforeAll\nbeforeEach\ntest\nafterEach\nafterAll\n")
    test.matches(output, "case setup failure")
    test.eq(trace("setupcasefailtest"), "beforeEach\nafterEach\nafterAll\n")
    test.matches(output, "setup failure")
    test.eq(trace("setupfailtest"), "beforeAll\nafterAll\n")
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.scopesKeepDeliveryExplicitAndRejectUnassignedSuites()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute(("mkdir -p %q"):format(dir .. "/tests")) == 0)
    local path = dir .. "/tests/run.lua"
    write(path, read(ROOT .. "/tests/run.lua"))
    write(dir .. "/tests/unittest.lua", "return {passes = function() end}\n")
    write(dir .. "/tests/shiptest.lua", "return {ships = function() end}\n")
    write(dir .. "/tests/groups.lua", 'return {}, {scopes = {unittest = "unit", shiptest = "delivery"}}\n')
    local json = require("testjson")
    local ordinary = json.decode(runJson(dir, "--jobs=1 --fresh --json"))
    test.eq(ordinary.total, 1)
    test.eq(ordinary.tests[1].scope, "unit")
    local delivery = json.decode(runJson(dir, "shiptest --jobs=1 --json"))
    test.eq(delivery.total, 1)
    test.eq(delivery.tests[1].scope, "delivery")
    test.eq(json.decode(runJson(dir, "--scope=all --jobs=1 --json")).total, 2)
    test.eq(json.decode(runJson(dir, "--scope=unit --jobs=1 --json")).total, 1)
    write(dir .. "/tests/groups.lua", 'return {}, {scopes = {unittest = "unit"}}\n')
    test.matches(run(dir, "--list-suites"), "shiptest has no valid scope")
    os.remove(dir .. "/tests/groups.lua")
    test.eq(json.decode(runJson(dir, "--jobs=1 --json")).total, 2)
    os.execute(("rm -rf %q"):format(dir))
end

-- A scope glob claims the suites no name does, and one matching nothing is
-- refused rather than quietly scoping nothing. A group's `!name` takes a
-- suite its glob matched back out, and only one the group holds.
function M.scopeGlobsAndGroupExclusionsHoldTheirMembers()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute(("mkdir -p %q"):format(dir .. "/tests")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))
    write(dir .. "/tests/unittest.lua", "return {passes = function() end}\n")
    write(dir .. "/tests/peonetest.lua", "return {passes = function() end}\n")
    write(dir .. "/tests/petwotest.lua", "return {passes = function() end}\n")
    write(
        dir .. "/tests/groups.lua",
        'return {}, {scopes = {unittest = "unit", petwotest = "delivery"}, scopeGlobs = {["pe*test"] = "component"}}\n'
    )
    local json = require("testjson")
    local component = json.decode(runJson(dir, "--scope=component --jobs=1 --fresh --json"))
    test.eq(component.total, 1)
    test.eq(component.tests[1].scope, "component")
    test.eq(json.decode(runJson(dir, "--scope=delivery --jobs=1 --json")).total, 1)
    write(
        dir .. "/tests/groups.lua",
        'return {pe = {"pe*test", "!petwotest"}, stray = {"pe*test", "!unittest"}}, '
        .. '{scopes = {unittest = "unit", peonetest = "unit", petwotest = "unit"}, '
        .. 'scopeGlobs = {["zz*test"] = "unit"}}\n'
    )
    test.matches(run(dir, "--list-suites"), "scopes zz%*test, which matches no suite")
    write(
        dir .. "/tests/groups.lua",
        'return {pe = {"pe*test", "!petwotest"}, stray = {"pe*test", "!unittest"}}, '
        .. '{scopes = {unittest = "unit", peonetest = "unit", petwotest = "unit"}}\n'
    )
    test.eq(run(dir, "--scope=all --group=pe --list-suites"):trim(), "peonetest")
    test.matches(run(dir, "--group=stray --list-suites"), "excludes unittest, which it does not hold")
    os.execute(("rm -rf %q"):format(dir))
end

-- A suite or case tests/groups.lua requires of one runtime is reported as not
-- executed, with its reason, on the other, and a held-back suite is never
-- loaded. Whichever runtime runs this, exactly one side of each pair runs, and
-- here the side that runs fails, to show that it did.
function M.runtimeRequirementsHoldBackWhatTheEngineCannotRun()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute(("mkdir -p %q"):format(dir .. "/tests")) == 0)
    write(dir .. "/tests/run.lua", read(ROOT .. "/tests/run.lua"))
    write(dir .. "/tests/vmonlytest.lua", 'error("a held-back suite was loaded")\n')
    write(dir .. "/tests/coreonlytest.lua", 'error("a held-back suite was loaded")\n')
    write(
        dir .. "/tests/mixedtest.lua",
        'return {vmcase = function() error("a held-back case ran") end, '
        .. 'corecase = function() error("a held-back case ran") end, plain = function() end}\n'
    )
    write(
        dir .. "/tests/groups.lua",
        "return {}, {scopes = {vmonlytest = 'unit', coreonlytest = 'unit', mixedtest = 'unit'}, runtimes = {"
        .. "vmonlytest = {runtime = 'vm', reason = 'vm reason'}, "
        .. "coreonlytest = {runtime = 'core', reason = 'core reason'}, "
        .. "['mixedtest/vmcase'] = {runtime = 'vm', reason = 'vm case'}, "
        .. "['mixedtest/corecase'] = {runtime = 'core', reason = 'core case'}}}\n"
    )
    local json = require("testjson")
    local report = json.decode(runJson(dir, "--jobs=1 --fresh --json"))
    local byId = {}
    for _, record in ipairs(report.tests) do
        byId[record.id] = record
    end
    test.eq(report.notExecuted, 2)
    test.eq(report.failed, 2)
    test.eq(byId["mixedtest/plain"].status, "passed")
    local held = byId["vmonlytest/<runtime>"] and "vm" or "core"
    local other = held == "vm" and "core" or "vm"
    test.eq(byId[held .. "onlytest/<runtime>"].status, "not-executed")
    test.matches(byId[held .. "onlytest/<runtime>"].notExecuted.reason, held .. " reason")
    test.eq(byId[other .. "onlytest/<runtime>"], nil)
    test.eq(byId["mixedtest/" .. held .. "case"].status, "not-executed")
    test.matches(byId["mixedtest/" .. held .. "case"].notExecuted.reason, held .. " case")
    test.eq(byId["mixedtest/" .. other .. "case"].status, "failed")
    test.eq(byId[other .. "onlytest/<load>"].status, "failed")
    write(
        dir .. "/tests/groups.lua",
        "return {}, {scopes = {vmonlytest = 'unit', coreonlytest = 'unit', mixedtest = 'unit'}, runtimes = {"
        .. "gonetest = {runtime = 'vm', reason = 'stale'}}}\n"
    )
    test.matches(run(dir, "--list-suites"), "gonetest, which names no suite")
    os.execute(("rm -rf %q"):format(dir))
end

return M
