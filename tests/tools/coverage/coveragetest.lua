-- The report is deliberately static: exercise it as a user does, through the public
-- command, and inspect the artifacts rather than reaching into its implementation.
local test = require("assert")
local json = require("testjson")
local highlight = require("nupp.tools.doc.highlight")
local M = {}

local ROOT = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
if not ROOT then
    local p = assert(io.popen("pwd"))
    ROOT = p:read("*l")
    p:close()
end

-- Started as processes: `nupp test` runs the runner and its workers.
local NUPP = require("helpers.nuppcommand").command

local function read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

local function coverageReportRunsAndWritesBrowsableArtifacts()
    local out = os.tmpname()
    os.remove(out)
    -- Any suite produces the same report: what is instrumented is the compiler,
    -- so every one of its files is in the artifacts whatever ran. This one is
    -- seven quick tests both runners execute, where `runnertest` spawns copies
    -- of the runner and ran them all under an instrumented compiler -- thirty
    -- seconds of the forty-seven this case cost, for coverage percentages
    -- nothing here asserts. (`pathtest` served until the VM runner began
    -- leaving it to LuaJIT, which made the run report coverage of nothing.)
    local command = ("cd %q && %s test --coverage --coverage-out %q coveragereporttest 2>&1"):format(ROOT, NUPP, out)
    local pipe = assert(io.popen(command))
    local output = pipe:read("*a")
    local closed, reason, status = pipe:close()
    assert(closed or (reason == "exit" and status == 0), output)
    test.matches(output, "coverage: lines")
    local report = json.decode(read(out .. "/coverage.json"))
    test.eq(report.schemaVersion, 1)
    assert(#report.files > 0, "coverage report has source files")
    assert(report.summary.lines.total > 0, "coverage report has executable lines")
    assert(report.summary.lines.covered > 0, "the run reached instrumented code")
    -- A module the suite loaded ran its top level, and its first statement is there.
    local first = nil
    for _, file in ipairs(report.files) do
        if file.path == "src/nupp/tools/coverage.nupp" then
            for _, site in ipairs(file.sites) do
                if site.kind == "statement" and (not first or site.line < first.line) then
                    first = site
                end
            end
        end
    end
    assert(first and first.count > 0, "a loaded module's top level is counted")
    local index = read(out .. "/index.html")
    test.matches(index, "<details")
    test.matches(index, "Missed arms")
    assert(#index < 1024 * 1024, "coverage index stays below one megabyte")
    assert(not index:find("Nupp source", 1, true), "coverage index does not embed source pages")
    assert(index:find("--bg:#0d1117", 1, true), "coverage report uses dark theme")
    assert(index:find(".nuppdoc-token-keyword", 1, true), "coverage CSS styles syntax")
    assert(
        index:find("href='files/src/nupp/tools/coverage.nupp/index.html'", 1, true),
        "coverage index links to a file page"
    )
    local filePage = read(out .. "/files/src/nupp/tools/coverage.nupp/index.html")
    test.matches(filePage, "Nupp source")
    assert(filePage:find("<nav class=breadcrumbs aria-label=Breadcrumb>", 1, true), "coverage pages have breadcrumbs")
    assert(
        filePage:find("href='../../../../../directories/src/index.html'>src</a>", 1, true),
        "coverage breadcrumbs link each parent layer"
    )
    assert(
        filePage:find("href='../../../../../directories/src/nupp/tools/index.html'>tools</a>", 1, true),
        "coverage breadcrumbs link nested parent layers"
    )
    assert(not index:find("location.hash", 1, true), "coverage navigation uses real pages")
    assert(
        index:find("<details open><summary><a href='directories/src/index.html'", 1, true),
        "coverage tree opens its first level"
    )
    assert(
        index:find("<details open><summary><a href='directories/src/nupp/index.html'", 1, true),
        "coverage tree opens its second level"
    )
    local toolsPage = read(out .. "/directories/src/nupp/tools/index.html")
    assert(
        toolsPage:find("href='../../../../files/src/nupp/tools/coverage.nupp/index.html'", 1, true),
        "directory summaries link to file pages"
    )
    local query = assert(
        io.popen(("cd %q && %s test --coverage --report-json --coverage-out %q"):format(ROOT, NUPP, out))
    )
    local queried = query:read("*a")
    local queryClosed, queryReason, queryStatus = query:close()
    assert(queryClosed or (queryReason == "exit" and queryStatus == 0), queried)
    local queriedReport = json.decode(queried)
    test.eq(queriedReport.schemaVersion, 1)
    assert(#queriedReport.files > 0, "report JSON query has every file")
    assert(index:find(".tree a:hover", 1, true), "coverage tree has a hover state")
    assert(index:find("class=sort-indicator", 1, true), "sortable headings show an indicator")
    assert(index:find("aria-sort=none", 1, true), "sortable headings expose their state")
    assert(index:find("td>.status{margin-right:.45rem}", 1, true), "table status dots leave room before filenames")
    local tree = assert(index:match("<nav class=tree>(.-)</nav>"), "coverage tree")
    assert(not tree:find("class='status", 1, true), "file tree omits status circles")
    assert(tree:find("class='file partial'", 1, true), "file tree colors coverage state")
    assert(not tree:find("class=badge", 1, true), "file tree omits percentage badges")
    assert(index:find("class=sidebar-resizer role=separator", 1, true), "sidebar is resizable")
    assert(index:find("data-key=missedLines", 1, true), "missed lines are sortable")
    assert(index:find("data-key=functions", 1, true), "functions are sortable")
    assert(index:find("data-key=missedFunctions", 1, true), "missed functions are sortable")
    assert(index:find("data-key=missedArms", 1, true), "missed arms are sortable")
    test.matches(read(out .. "/lcov.info"), "SF:src/nupp/compiler/")
    assert(os.execute("rm -rf " .. string.format("%q", out)) == 0)
end

-- Building and reporting over an instrumented compiler is coverage work, not a
-- prerequisite for an ordinary test run. The coverage mode sets this for the
-- test process; the cheap syntax-highlighting assertion below still runs normally.
if os.getenv("NUPP_COVERAGE") == "1" then
    M.coverageReportRunsAndWritesBrowsableArtifacts = coverageReportRunsAndWritesBrowsableArtifacts
end

function M.highlightsLongCommentsAcrossSourceLines()
    local nupp = highlight.codeLines("--[[ outer\ninside\n]]\nlocal value = 1", "nupp")
    assert(nupp[1]:find("nuppdoc-token-comment", 1, true))
    assert(nupp[2]:find("nuppdoc-token-comment", 1, true))
    assert(nupp[3]:find("nuppdoc-token-comment", 1, true))
    local lua = highlight.codeLines("--[[ outer\ninside\n]]\nlocal value = 1", "lua")
    assert(lua[1]:find("nuppdoc-token-comment", 1, true))
    assert(lua[2]:find("nuppdoc-token-comment", 1, true))
    assert(lua[3]:find("nuppdoc-token-comment", 1, true))
end

-- The core lowering instruments a module with the sites `nupp.compiler.coverage`
-- numbers, so a report reads its counters against the manifest the build
-- recorded. These hold both of its function builders, the partial evaluator and
-- `functiongraph`, to the same counts, and an uninstrumented chunk to exactly
-- what it was.
local FIXTURE = table.concat(
    {
        "module sample",
        "",
        "local record Counter",
        "    count: integer",
        "",
        "    function bump(self): nil",
        "        self.count = self.count + 1",
        "    end",
        "end",
        "",
        "local function classify(n: integer): string",
        "    if n < 0 then",
        "        return \"negative\"",
        "    elseif n == 0 then",
        "        return \"zero\"",
        "    end",
        "    local label = switch n do",
        "        case 1 -> \"one\"",
        "        case 2 -> \"two\"",
        "        else -> \"many\"",
        "    end",
        "    return label",
        "end",
        "",
        "local function find(items: {string}, wanted: string): integer?",
        "    for index, item in ipairs(items) do",
        "        if item == wanted then",
        "            return index",
        "        end",
        "    end",
        "    return nil",
        "end",
        "",
        "local function lookup(items: {string}, wanted: string): string",
        "    if position = find(items, wanted) then",
        "        return \"at \" .. position",
        "    end",
        "    return \"absent\"",
        "end",
        "",
        "export function run(): string",
        "    local counter = Counter(count = 0)",
        "    local parts: {string} = {}",
        "    for n = -1, 3 do",
        "        counter:bump()",
        "        parts[#parts + 1] = classify(n)",
        "    end",
        "    local total = 0",
        "    repeat",
        "        total = total + 1",
        "    until total >= 3",
        "    while total > 0 do",
        "        total = total - 1",
        "    end",
        "    local twice = |x: integer| -> x * 2",
        "    parts[#parts + 1] = tostring(twice(counter.count))",
        "    parts[#parts + 1] = lookup({\"a\", \"b\"}, \"b\")",
        "    parts[#parts + 1] = lookup({\"a\"}, \"z\")",
        "    return table.concat(parts, \",\")",
        "end",
        "",
        "export function unused(): integer",
        "    return 1",
        "end",
        "",
    },
    "\n"
)

-- Where the fixture says it is. Nothing reads the file: it is checked from the text.
local function fixturePath()
    return "coverage-fixture/sample.nupp"
end

local checkEnv = nil

-- A fresh check of `path` as module `name`: each backend annotates the tree it
-- lowers, so neither is handed one the other has been over. The environment is
-- shared, so what the module imports is checked once.
local function checked(path, name, source)
    local isolated = source ~= nil
    local env
    if isolated then
        -- A renamed copy has its own checker facts and never consults a cached
        -- product for the real module at this same coverage source path.
        env = require("nupp.compiler.project.env").new(ROOT, {cache = false})
    else
        checkEnv = checkEnv or require("nupp.compiler.project.env").new(ROOT)
        env = checkEnv
        source = path == fixturePath() and FIXTURE or nil
    end
    local collected = {}
    local result = require("nupp.tools.cli.compile").check(path, env, {moduleName = name}, collected, source)
    assert(result, "the fixture checks: " .. tostring(collected[1] and (collected[1].msg or collected[1].message)))
    if isolated then
        test.eq(result.moduleName, name, "isolated checker module identity")
        test.eq(result.declaredModuleName, name, "the source header matches before facts are produced")
    end

    return result
end

-- The core chunk of module `name` at `path`, and its sites when `covered`
-- instruments it. `routed` builds each function with the partial evaluator
-- where it can, as a build does; otherwise `functiongraph` builds them all.
local function lowered(path, name, covered, routed, source)
    local result = checked(path, name, source)
    local coverage = require("nupp.compiler.coverage")
    local index = covered and coverage.instrument(result.root, path) or nil
    local version = 8
    local profile = require("nupp.compiler.vm.taggedprofile").forVersion(version)
    if routed then
        profile = require("nupp.compiler.pe.route").profile(profile)
    end
    local ok, bytes = pcall(function()
        local catalog = require(
            "helpers.recordfactory"
        ).describe({{name = name, path = path, parsed = result, diagnostics = {}}}, name)
        local graphs = require("nupp.compiler.vm.programgraph").compile(catalog, profile)
        local executable = require("nupp.compiler.vm.coregraphexecutable").fromChecked(graphs, version)

        return require("nupp.compiler.vm.coreartifact").chunk(executable)
    end)
    coverage.clear(result.root)
    if not ok then
        error(bytes, 0)
    end

    return bytes, index and index.manifest or nil, profile
end

function M.anUninstrumentedChunkIsUnchanged()
    local path = fixturePath()
    local ordinary = lowered(path, "sample", false, true)
    assert(not ordinary:find("nupp.runtime.coveragecounter", 1, true), "an ordinary chunk carries no probes")
    local instrumented, manifest = lowered(path, "sample", true, true)
    assert(instrumented:find("nupp.runtime.coveragecounter", 1, true), "an instrumented chunk probes")
    assert(instrumented:find(path, 1, true), "a probe files its hits under the module's path")
    assert(#manifest.sites > 40, "the fixture's sites are numbered")
    local again = lowered(path, "sample", false, true)
    test.eq(again, ordinary, "a module no longer instrumented lowers as it did")
end

-- What a built program carries: a store of a key in a file's counts is one
-- more hit of it where the runner flushes counts from.
function M.theCountersModuleCountsWhereTheRunnerReads()
    local counters = require("nupp.runtime.coveragecounter")
    local outer = rawget(_G, "__nuppCoverage")
    rawset(_G, "__nuppCoverage", nil)
    local ok, problem = pcall(function()
        local file = counters["src/a.nupp"]
        file["3"] = "3"
        file["3"] = "3"
        file["7:true"] = "7:true"
        test.eq(rawget(file, "3"), nil, "a file's counts stay empty, so every store counts")
        local hits = rawget(_G, "__nuppCoverage").hits["src/a.nupp"]
        test.eq(hits["3"], 2, "each store of a key counts it")
        test.eq(hits["7:true"], 1, "a branch outcome counts under its own key")
        -- A harness that swaps the global counts into its own.
        local own = {hits = {}}
        rawset(_G, "__nuppCoverage", own)
        file["3"] = "3"
        test.eq(own.hits["src/a.nupp"]["3"], 1, "counts go where the global is now")
    end)
    rawset(_G, "__nuppCoverage", outer)
    assert(ok, problem)
end

-- The counts of one run of `run`, filed under `path`, with the process's own
-- counters, if it has any, left as they were.
local function countedRun(path, run)
    local outer = rawget(_G, "__nuppCoverage")
    rawset(_G, "__nuppCoverage", nil)
    local ok, result = pcall(run)
    local counters = rawget(_G, "__nuppCoverage")
    local hits = counters and counters.hits[path] or {}
    rawset(_G, "__nuppCoverage", outer)
    if not ok then
        error(result, 0)
    end

    return result, hits
end

-- The fixture instrumented, lowered and run once: what it answered, its
-- counts, its sites and how many of its functions the evaluator built.
local function fixtureRun(routed)
    local path = fixturePath()
    local bytes, manifest, profile = lowered(path, "sample", true, routed)
    local answer, hits = countedRun(path, function()
        local module, problem = load(bytes, "@" .. path, "b")
        assert(problem == nil, problem)

        return module.run()
    end)
    local evaluated = 0
    for _, taken in pairs(profile.routes or {}) do
        evaluated = evaluated + (taken == true and 1 or 0)
    end

    return answer, hits, manifest, evaluated
end

local function assertFixtureCounts(hits, manifest)
    local numbered, byLine = {}, {}
    for _, site in ipairs(manifest.sites) do
        numbered[tostring(site.id)] = site
        if site.kind == "statement" then
            byLine[site.line] = (byLine[site.line] or 0) + (hits[tostring(site.id)] or 0)
        end
    end
    local reached = 0
    for key, count in pairs(hits) do
        local id, outcome = key:match("^(%d+)(.*)$")
        local site = assert(numbered[id], "the run counted site " .. key .. ", which the build never numbered")
        test.eq(outcome ~= "", site.kind == "branch", "only a branch counts an outcome: " .. key)
        assert(count > 0, "a counted site was reached")
        reached = reached + 1
    end
    assert(reached > 40, "the run reached the sites it was written to reach, not " .. reached)
    -- Line numbers are the fixture's: the loop of `run` calls `bump` and
    -- `classify` five times, and `classify` answers "negative" once.
    test.eq(byLine[7], 5, "a method body's statement counts each call")
    test.eq(byLine[13], 1, "a branch's statement counts the times it was taken")
    test.eq(byLine[22], 3, "a statement after two early returns counts what reached it")
    test.eq(byLine[50], 3, "a repeat body counts each iteration")
    test.eq(byLine[53], 3, "a while body counts each iteration")
    test.eq(byLine[3], 1, "the module's top level counts as it loads")
    for _, site in ipairs(manifest.sites) do
        local id = tostring(site.id)
        if site.name == "unused" then
            test.eq(hits[id], nil, "an uncalled function is not counted")
        elseif site.name == "classify" then
            test.eq(hits[id], 5, "a function counts each entry")
        elseif site.kind == "branch" and site.line == 12 then
            test.eq(hits[id .. ":true"], 1, "`n < 0` held once")
            test.eq(hits[id .. ":false"], 4, "and did not four times")
        elseif site.kind == "branch" and site.line == 35 then
            test.eq(hits[id .. ":true"], 1, "a binding clause counts the value it bound")
            test.eq(hits[id .. ":false"], 1, "and the nil it did not")
        elseif site.kind == "branch" and site.line == 18 then
            test.eq(hits[id .. ":true"], 1, "a switch arm counts its match")
            test.eq(hits[id .. ":false"], 2, "and each value it passed on")
        end
    end
end

local EXPECTED = "negative,zero,one,two,many,10,at 2,absent"

function M.functionGraphCountsWhatItRuns()
    local answer, hits, manifest = fixtureRun(false)
    test.eq(answer, EXPECTED, "an instrumented module answers what it did")
    assertFixtureCounts(hits, manifest)
end

function M.theEvaluatorCountsWhatFunctionGraphCounts()
    local answer, hits, manifest, evaluated = fixtureRun(true)
    test.eq(answer, EXPECTED, "an instrumented module answers what it did")
    assert(evaluated > 0, "the evaluator built none of the fixture's functions")
    assertFixtureCounts(hits, manifest)
    local _, reference = fixtureRun(false)
    for key, count in pairs(reference) do
        test.eq(hits[key], count, "the evaluator counts site " .. key .. " as functiongraph does")
    end
    for key in pairs(hits) do
        assert(reference[key], "the evaluator counted site " .. key .. ", which functiongraph does not")
    end
end

return M
