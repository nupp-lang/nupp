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
        "local function graded(n: integer, strict: boolean): string",
        "    local grade = switch n do",
        "        case 1 where strict -> \"strict\"",
        "        case 1, 2 -> \"low\"",
        "        else -> \"high\"",
        "    end",
        "    return grade",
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
        "    parts[#parts + 1] = graded(1, true) .. graded(1, false) .. graded(3, false)",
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

-- The line of the fixture that holds `text`, which only one does.
local function lineOf(text)
    local found, at = nil, 0
    for line in (FIXTURE .. "\n"):gmatch("(.-)\n") do
        at = at + 1
        if line:find(text, 1, true) then
            assert(found == nil, "two fixture lines hold " .. text)
            found = at
        end
    end

    return assert(found, "no fixture line holds " .. text)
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
-- counts, its sites and the names of its functions the evaluator built.
local function fixtureRun(routed)
    local path = fixturePath()
    local bytes, manifest, profile = lowered(path, "sample", true, routed)
    local answer, hits = countedRun(path, function()
        local module, problem = load(bytes, "@" .. path, "b")
        assert(problem == nil, problem)

        return module.run()
    end)
    local evaluated = {}
    for owner, taken in pairs(profile.routes or {}) do
        if taken == true and owner.kind == "function" then
            evaluated[owner.name] = true
        end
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
    -- The loop of `run` calls `bump` and `classify` five times, and
    -- `classify` answers "negative" once.
    test.eq(byLine[lineOf("self.count = self.count + 1")], 5, "a method body's statement counts each call")
    test.eq(byLine[lineOf("return \"negative\"")], 1, "a branch's statement counts the times it was taken")
    test.eq(byLine[lineOf("return label")], 3, "a statement after two early returns counts what reached it")
    test.eq(byLine[lineOf("total = total + 1")], 3, "a repeat body counts each iteration")
    test.eq(byLine[lineOf("total = total - 1")], 3, "a while body counts each iteration")
    test.eq(byLine[lineOf("local record Counter")], 1, "the module's top level counts as it loads")
    -- `graded` is asked about 1 twice, and its guard holds once. A guarded
    -- arm counts as the legacy lowering counted it: the arm and its branch
    -- when the value matches, whatever its guard then answers.
    test.eq(byLine[lineOf("case 1 where strict")], 2, "a guarded arm's statement counts each match")
    test.eq(byLine[lineOf("case 1, 2")], 1, "an arm after a failed guard counts the value it took")
    test.eq(byLine[lineOf("else -> \"high\"")], 1, "an else arm counts what reached it")
    local lines = {
        negative = lineOf("if n < 0 then"),
        bound = lineOf("if position = find"),
        one = lineOf("case 1 -> \"one\""),
        guarded = lineOf("case 1 where strict"),
        low = lineOf("case 1, 2"),
    }
    for _, site in ipairs(manifest.sites) do
        local id = tostring(site.id)
        if site.name == "unused" then
            test.eq(hits[id], nil, "an uncalled function is not counted")
        elseif site.name == "classify" then
            test.eq(hits[id], 5, "a function counts each entry")
        elseif site.kind == "branch" and site.line == lines.negative then
            test.eq(hits[id .. ":true"], 1, "`n < 0` held once")
            test.eq(hits[id .. ":false"], 4, "and did not four times")
        elseif site.kind == "branch" and site.line == lines.bound then
            test.eq(hits[id .. ":true"], 1, "a binding clause counts the value it bound")
            test.eq(hits[id .. ":false"], 1, "and the nil it did not")
        elseif site.kind == "branch" and site.line == lines.one then
            test.eq(hits[id .. ":true"], 1, "a switch arm counts its match")
            test.eq(hits[id .. ":false"], 2, "and each value it passed on")
        elseif site.kind == "branch" and site.line == lines.guarded then
            test.eq(hits[id .. ":true"], 2, "a guarded arm counts its match, not its guard")
            test.eq(hits[id .. ":false"], 1, "and the value it did not match")
        elseif site.kind == "branch" and site.line == lines.low then
            test.eq(hits[id .. ":true"], 1, "the arm a failed guard passed to counts its match")
            test.eq(hits[id .. ":false"], 1, "and the value it passed on")
        end
    end
end

local EXPECTED = "negative,zero,one,two,many,10,at 2,absent,strictlowhigh"

function M.functionGraphCountsWhatItRuns()
    local answer, hits, manifest = fixtureRun(false)
    test.eq(answer, EXPECTED, "an instrumented module answers what it did")
    assertFixtureCounts(hits, manifest)
end

function M.theEvaluatorCountsWhatFunctionGraphCounts()
    local answer, hits, manifest, evaluated = fixtureRun(true)
    test.eq(answer, EXPECTED, "an instrumented module answers what it did")
    -- The functions whose probes the core form places: a clause's outcomes,
    -- a binding clause's, a switch arm's and a guarded arm's. One the
    -- evaluator refused would count as `functiongraph` does by being it.
    for _, name in ipairs({"classify", "lookup", "graded", "find", "run"}) do
        assert(evaluated[name], "the evaluator did not build " .. name)
    end
    assertFixtureCounts(hits, manifest)
    local _, reference = fixtureRun(false)
    for key, count in pairs(reference) do
        test.eq(hits[key], count, "the evaluator counts site " .. key .. " as functiongraph does")
    end
    for key in pairs(hits) do
        assert(reference[key], "the evaluator counted site " .. key .. ", which functiongraph does not")
    end
end

-- A switch of an `else` arm alone has no case to hang its arm on: the
-- evaluator builds it (`functiongraph` asks for a case), and a count before
-- the arm does not take the arm's place.
function M.aSwitchOfOnlyAnElseArmGivesItsValueCounted()
    local path = "coverage-fixture/onlyelse.nupp"
    local source = table.concat(
        {
            "module onlyelse",
            "",
            "export function run(n: integer): string",
            "    local label = switch n do",
            "        else -> \"only\"",
            "    end",
            "    return label .. n",
            "end",
            "",
        },
        "\n"
    )
    for _, covered in ipairs({false, true}) do
        local bytes, manifest, profile = lowered(path, "onlyelse", covered, true, source)
        local built = false
        for owner, taken in pairs(profile.routes) do
            built = built or owner.kind == "function" and owner.name == "run" and taken == true
        end
        assert(built, "the evaluator builds a switch of an else arm alone")
        local answer, hits = countedRun(path, function()
            local module, problem = load(bytes, "@" .. path, "b")
            assert(problem == nil, problem)

            return module.run(3)
        end)
        test.eq(answer, "only3", covered and "a counted else arm gives its value" or "an else arm gives its value")
        if covered then
            local arm = nil
            for _, site in ipairs(manifest.sites) do
                if site.kind == "statement" and site.line == 5 then
                    arm = site
                end
            end
            test.eq(hits[tostring(assert(arm, "the else arm is a site").id)], 1, "the else arm counts its run")
        else
            test.eq(next(hits), nil, "an ordinary chunk counts nothing")
        end
    end
end

-- What `nupp test --coverage` asks of a build: the program a coverage build
-- packages is instrumented and carries its counters, the build state records
-- the sites the lowering numbered, and neither build is handed the other's
-- bundle or leaves its instrumentation on what the next one compiles.
function M.aCoverageBuildPackagesAnInstrumentedProgram()
    if os.getenv("NUPP_CORE_RUNTIME") == nil then
        test.suite.skip("no core runtime to package a binary with")
        return
    end
    local fs = require("nupp.compiler.fs")
    local project = require("nupp.tools.build.project")
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    assert(
        fs.writeFile(
            fs.join(dir, "nupp.lua"),
            [[return {build = {kind = "binary", stub = "nupp", entries = {"main"}}}]]
        )
    )
    assert(
        fs.writeFile(
            fs.join(dir, "main.nupp"),
            table.concat(
                {
                    "local function pick(n: integer): string",
                    "    if n > 0 then",
                    "        return \"positive\"",
                    "    end",
                    "    return \"other\"",
                    "end",
                    "",
                    "print(pick(1))",
                    "",
                },
                "\n"
            )
        )
    )

    -- One build of the project: its program bundle and its recorded sites.
    local function build(covered)
        local produced, diagnostics = {}, {}
        local status = project.build(dir, {
            coverage = covered,
            produced = produced,
            diagnostics = diagnostics,
            quiet = true,
        })
        local seen = {}
        for _, diagnostic in ipairs(diagnostics) do
            seen[#seen + 1] = tostring(diagnostic.code) .. " " .. tostring(diagnostic.msg)
        end
        test.eq(status, 0, "the build succeeds: " .. table.concat(seen, "; "))
        local bundle = nil
        for _, output in ipairs(produced.outputs or {}) do
            if output:match("%.bundle$") then
                assert(bundle == nil, "a binary has one program bundle")
                bundle = read(fs.join(dir, output))
            end
        end
        local state = require("nupp.tools.build.cache").loadState(fs.join(dir, "build/.nupp-state.json"))
        local manifest = nil
        for _, record in pairs(state.modules or {}) do
            if record.coverage ~= nil then
                assert(manifest == nil, "the project has one module to count")
                manifest = record.coverage
            end
        end

        return assert(bundle, "the build names its program bundle"), manifest
    end

    local ok, problem = pcall(function()
        local ordinary, unrecorded = build(false)
        assert(not ordinary:find("nupp.runtime.coveragecounter", 1, true), "an ordinary program carries no counters")
        test.eq(unrecorded, nil, "an ordinary build records no sites")

        local instrumented, manifest = build(true)
        assert(
            instrumented:find("nupp.runtime.coveragecounter", 1, true),
            "a coverage build is not handed the ordinary bundle, and its program carries the counters"
        )
        assert(manifest, "a coverage build records the module it instrumented")
        assert(instrumented:find(manifest.path, 1, true), "a probe files its hits under the recorded path")
        local kinds = {}
        for _, site in ipairs(manifest.sites) do
            kinds[site.kind] = (kinds[site.kind] or 0) + 1
        end
        assert(
            (kinds["function"] or 0) >= 1 and (kinds.branch or 0) >= 1 and (kinds.statement or 0) >= 4,
            "the state records the sites the lowering numbered: " .. json.encode(kinds)
        )

        local again, cleared = build(false)
        test.eq(again, ordinary, "an ordinary build after it is neither instrumented nor handed its bundle")
        test.eq(cleared, nil, "and records no sites")
    end)
    assert(os.remove(dir, true))
    assert(ok, problem)
end

return M
