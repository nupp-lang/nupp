local testAssert = require("assert")
local cache = require("nupp.tools.build.cache")
local fingerprint = require("nupp.compiler.project.fingerprint")
local fs = require("nupp.compiler.fs")
local json = require("testjson")
local parallelcheck = require("nupp.tools.build.parallelcheck")
local modules = require("nupp.tools.build.modules")
local process = require("nupp.compiler.process")
local stable = require("nupp.compiler.stable")
local store = require("nupp.compiler.project.store")
local time = require("coroutine")

local HERE = require("helpers.paths").absoluteTests
local ROOT = assert(HERE:match("^(.*)/[^/]+$"), "tests directory has no parent")
local NUPP = ROOT .. "/bin/nupp"

local function write(path, text)
    local directory = path:match("^(.*)/[^/]+$")
    if directory then
        assert(process.run(process.mkdirCommand(directory)) == 0)
    end
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local function projectFiles(withErrors)
    local files = {
        ["nupp.lua"] = 'return {include = {"src"}}\n',
        [
            "src/box.nupp"
        ] = [[
local box = {}

record box.Value
    number: number
end

function box.newValue(number: number): box.Value
    return box.Value(number = number)
end

return box
]],
        [
            "src/resource.nupp"
        ] = [[
local resource = {}

record resource.Handle
    value: number
end

local function closeHandle(takes handle: resource.Handle): nil
    handle.value = 0
end

function resource.open(value: number): affine(resource.Handle, closeHandle)
    return resource.Handle(value = value)
end

return resource
]],
        [
            "src/left.nupp"
        ] = [[
local box = require("box")

local function value(): number
    return box.newValue(20).number
end

return {value = value}
]],
        [
            "src/right.nupp"
        ] = [[
local resource = require("resource")

local function value(): number
    local handle = resource.open(22)
    return handle.value
end

return {value = value}
]],
        [
            "src/join.nupp"
        ] = [[
local left = require("left")
local right = require("right")

local function answer(): number
    return left.value() + right.value()
end

return {answer = answer}
]],
        ["src/qualified.nupp"] = [[
module qualified

export function value(): number
    return 42
end
]],
        [
            "src/qualified_user.nupp"
        ] = [[
local function value(): number
    return qualified.value()
end

return {value = value}
]],
        [
            "src/cycle_a.nupp"
        ] = [[
local cycleB = require("cycle_b")
local cycleA = {}

function cycleA.base(): number
    return 1
end

function cycleA.value(): number
    return cycleB.value() + 1
end

return cycleA
]],
        [
            "src/cycle_b.nupp"
        ] = [[
local cycleA = require("cycle_a")
local cycleB = {}

function cycleB.value(): number
    return cycleA.base() + 1
end

return cycleB
]],
        [
            "src/external.nupp"
        ] = "local function add(a: number, b: number): number return a + b end\nreturn {add = add}\n",
        [
            "src/external_user.nupp"
        ] = [[
local external = require("external")
local value: number = external.add(20, 22)
return value
]],
    }
    for index = 1, 8 do
        local name = ("layer%02d"):format(index)
        local dependency = index == 1 and "join" or ("layer%02d"):format(index - 1)
        files[
            "src/" .. name .. ".nupp"
        ] = (
            [[
local dependency = require(%q)

local function value(): number
    return dependency.%s() + 1
end

return {value = value}
]]
        ):format(dependency, index == 1 and "answer" or "value")
    end
    if withErrors then
        files["src/broken_a.nupp"] = "local wrong: string = 1\nreturn wrong\n"
        files["src/broken_b.nupp"] = 'local wrong: integer = "wrong"\nreturn wrong\n'
    end

    return files
end

local function tempProject(withErrors)
    local directory = os.tmpname()
    os.remove(directory)
    assert(process.run(process.mkdirCommand(directory)) == 0)
    for name, text in pairs(projectFiles(withErrors)) do
        write(directory .. "/" .. name, text)
    end

    return directory
end

local function checkState(directory)
    -- Cache bytes and compiler stamps belong to the selected compiler host.
    -- A VM package uses its plain-data codec rather than LuaJIT string.buffer.
    if os.getenv("NUPP_VM_CLI_IMAGE") or fs.readFile(ROOT .. "/.nupp/vm-cli/current") then
        local reader = directory .. "/read-check-state.lua"
        write(
            reader,
            [[
local cache = require("nupp.tools.build.cache")
local fingerprint = require("nupp.compiler.project.fingerprint")
local store = require("nupp.compiler.project.store")
local stable = require("nupp.compiler.stable")
local directory = assert(arg[1])
local contentCache = fingerprint.sharedCacheDir(directory .. "/build/cache")
local moduleHash = cache.moduleCompilerFingerprint(contentCache, fingerprint.contentDigest(true))
local saved = store.openValue(directory .. "/build/cache/checks.buf", "checks/1\0" .. moduleHash).value
assert(saved, "the check did not persist its state")
print(stable(saved))
]]
        )
        local code, output = process.capture({NUPP, "run", reader, directory}, {cwd = directory})
        assert(code == 0, "cannot read selected compiler check state: " .. output)
        return (output:gsub("\n$", ""))
    end
    local contentCache = fingerprint.sharedCacheDir(directory .. "/build/cache")
    local moduleHash = cache.moduleCompilerFingerprint(contentCache, fingerprint.contentDigest(true))
    local saved = store.openValue(directory .. "/build/cache/checks.buf", "checks/1\0" .. moduleHash).value
    assert(saved, "the check did not persist its state")

    return stable(saved)
end

local function workerPids(path)
    local file = io.open(path, "rb")
    if not file then
        return {}
    end
    local pids = {}
    for line in file:lines() do
        local pid = tonumber(line)
        if pid and pid > 1 then
            pids[pid] = true
        end
    end
    file:close()

    return pids
end

local function countKeys(values)
    local count = 0
    for _ in pairs(values) do
        count = count + 1
    end

    return count
end

local function coldCheck(directory, environment)
    os.remove(directory .. "/build/cache/checks.buf")
    local code, output = process.capture({NUPP, "check", "--json"}, {cwd = directory, env = environment,})
    local decoded, report = pcall(json.decode, output)
    assert(decoded, tostring(report) .. "\n" .. output)

    return code, report, checkState(directory)
end

-- Every file a build wrote, by path relative to `build`, caches aside.
local function buildOutputs(directory)
    local outputs = {}
    local list = assert(
        io.popen(
            ("cd '%s/build' && find . -type f -not -path './cache/*' -not -path './.bytecode/*'"):format(directory)
        )
    )
    for path in list:lines() do
        local file = assert(io.open(directory .. "/build/" .. path, "rb"))
        outputs[path] = file:read("*a")
        file:close()
    end
    list:close()

    return outputs
end

-- A build from nothing but the caches every command keeps, which a check would also
-- have had: no build state and no artifact.
local function coldBuild(directory, environment, extra)
    os.execute(
        (
            "cd '%s' && rm -f build/.nupp-state.json build/.nupp-complete && "
            .. "find build -name '*.lua' -not -path 'build/cache/*' -delete 2>/dev/null"
        ):format(directory)
    )
    local argv = {NUPP, "build", "--json"}
    for _, argument in ipairs(extra or {}) do
        argv[#argv + 1] = argument
    end
    local code, output = process.capture(argv, {cwd = directory, env = environment})
    local decoded, report = pcall(json.decode, output)
    assert(decoded, tostring(report) .. "\n" .. output)
    local outputs = buildOutputs(directory)
    local state = json.decode(assert(outputs["./.nupp-state.json"], "the build wrote no state"))
    outputs["./.nupp-state.json"] = nil
    -- How long a derive took, and whether this process had expanded it already, say
    -- nothing about the module.
    for _, record in pairs(state.modules or {}) do
        for _, derive in ipairs(record.derives or {}) do
            derive.durationMs, derive.cached = nil, nil
        end
    end

    return code, report, stable(outputs), stable(state)
end

local M = {}

local function runtimeLinkFixture(path, checked)
    return {
        inc = {
            env = {runtimeSourceRoots = {"build/cache/runtime-source"}},
            modulePath = function()
                return path
            end
        },
        selfContained = true,
        checked = checked and {assert = true} or {},
        linked = {},
        packaged = {},
        records = {assert = {interfaceHash = "checked", runtimeModules = {"dependency"}}},
        stage = function(name)
            testAssert.eq(name, "assert")
            return path
        end,
    }
end

function M.recursivelyStagedRuntimeSourcesRemainCompilerOwned()
    local context = runtimeLinkFixture("build/cache/runtime-source/assert.nupp", false)
    modules.linkPackagedRuntime("assert", context)
    testAssert.eq(context.packaged.assert, true, "recursively carried source belongs to the compiler")
    testAssert.eq(context.linked.assert, true)
    testAssert.eq(context.records.assert.compilerRuntime, true)
end

function M.lateRuntimeLinkingUpdatesAnExistingRecord()
    local context = runtimeLinkFixture("build/cache/runtime-source/assert.nupp", true)
    modules.linkPackagedRuntime("assert", context)
    testAssert.deepeq(context.records.assert, {
        interfaceHash = "checked",
        runtimeModules = {"dependency"},
        compilerRuntime = true
    })
end

function M.authoredSourcesAreNotClaimedAsCompilerRuntime()
    for _, path in ipairs({"src/assert.nupp", "build/cache/runtime-source-other/assert.nupp"}) do
        local context = runtimeLinkFixture(path, false)
        context.stage = function()
            error("an authored source must not be staged")
        end
        modules.linkPackagedRuntime("assert", context)
        testAssert.eq(context.packaged.assert, nil)
        testAssert.eq(context.linked.assert, nil)
        testAssert.eq(context.records.assert.compilerRuntime, nil)
    end
end

function M.coldPassesBoundEachRequestAndKeepCatalogOrder()
    local names, records, sources = {}, {}, {}
    for i = 1, 18 do
        local name = "module" .. i
        names[i] = name
        records[name] = {path = name .. ".nupp"}
        sources[records[name].path] = {bytes = i == 9 and 300000 or 100}
    end
    local at, sizes = 1, {}
    repeat
        local batch, after = parallelcheck.coreBatch(names, at, records, sources)
        testAssert.eq(after, at + #batch)
        assert(after > at)
        for index, name in ipairs(batch) do
            testAssert.eq(name, names[at + index - 1])
        end
        sizes[#sizes + 1] = #batch
        at = after
    until at > #names
    testAssert.deepeq(sizes, {8, 1, 8, 1})
    local empty, nextAt = parallelcheck.coreBatch({}, 1, {}, {})
    testAssert.eq(#empty, 0)
    testAssert.eq(nextAt, 1)
end

function M.workerPolicyKeepsSmallChecksSerialAndCapsAutomaticParallelism()
    testAssert.eq(parallelcheck.plan(63, 1048576, 8, nil).workers, 1, "module floor")
    testAssert.eq(parallelcheck.plan(64, 262143, 8, nil).workers, 1, "byte floor")
    testAssert.eq(parallelcheck.plan(64, 262144, 8, nil).workers, 6, "automatic cap")
    testAssert.eq(parallelcheck.plan(64, 262144, 2, nil).workers, 2, "available workers")
    testAssert.eq(parallelcheck.plan(4, 16, 8, 8).workers, 4, "explicit count")
    testAssert.eq(parallelcheck.plan(64, 262144, 8, 1).workers, 1, "serial escape hatch")
    testAssert.eq(parallelcheck.plan(64, 262144, 18, 12).workers, 8, "ordinary explicit cap")
    testAssert.eq(parallelcheck.plan(64, 262144, 18, 12, true).workers, 12, "cold core build capacity")
    testAssert.eq(parallelcheck.plan(64, 262144, 8, 12, true).workers, 8, "cold core build host limit")
    testAssert.eq(parallelcheck.plan(64, 262144, 18, 32, true).workers, 18, "cold core can use every available lane")
end

local function busiest(modules, place, lanes)
    local loads = {}
    for lane = 1, lanes do
        loads[lane] = 0
    end
    for _, module in ipairs(modules) do
        local lane = place[module.name]
        loads[lane] = loads[lane] + module.cost * (lane == module.owner and 1 or 1.5)
    end
    local most = 0
    for _, load in ipairs(loads) do
        most = math.max(most, load)
    end

    return most
end

function M.coldSupportResumesWithoutRecheckingMovedTrees()
    local modules, moved, checked, support, wanted = {}, {}, {}, {}, {}
    for i = 1, 51 do
        local module = {name = "m" .. i}
        modules[i] = module
        if i <= 17 then
            moved[i] = module.name
        elseif i <= 34 then
            checked[module.name] = module
        end
    end
    local included, scanned = {}, {}
    local work = 0

    local function include(name)
        work = work + 1
        testAssert.eq(support[name], nil)
        testAssert.eq(checked[name], nil)
        included[#included + 1] = name
        support[name] = {name = name, definitionsOnly = true}

        return true
    end

    local function scan(module)
        work = work + 1
        testAssert.eq(module.definitionsOnly, nil)
        testAssert.eq(#included, 17)
        scanned[#scanned + 1] = module.name
        wanted[module.name] = true
        wanted["m" .. (51 - ((#scanned - 1) % 17))] = true
    end

    local advance = require(
        "nupp.tools.build.catalogsupport"
    ).steps(modules, moved, checked, support, wanted, include, scan)
    repeat
        work = 0
        local done = advance()
        testAssert.eq(work <= 16 and (done or work > 0), true)
    until done
    testAssert.eq(#included, 34)
    testAssert.eq(#scanned, 34)
    for i = 1, 34 do
        testAssert.eq(scanned[i], "m" .. i)
        testAssert.eq(included[i], "m" .. (i <= 17 and i or i + 17))
    end
end

function M.coldLoweringMovesModulesOffTheBusiestLane()
    local anywhere = {true, true, true}
    local modules = {
        {name = "a", owner = 1, cost = 40, movable = anywhere},
        {name = "b", owner = 1, cost = 30, movable = anywhere},
        {name = "c", owner = 1, cost = 20, movable = anywhere},
        {name = "d", owner = 1, cost = 10, movable = {}},
        {name = "e", owner = 2, cost = 10, movable = anywhere},
    }
    local owned = {}
    for _, module in ipairs(modules) do
        owned[module.name] = module.owner
    end
    local place = parallelcheck.balanceLowering(modules, 3)
    testAssert.lt(busiest(modules, place, 3), busiest(modules, owned, 3), "the busiest lane lowers less")
    testAssert.eq(place.d, 1, "a module that cannot move stays with its owner")
    testAssert.eq(place.e, 2, "a light lane keeps its own modules")
    testAssert.deepeq(parallelcheck.balanceLowering(modules, 3), place, "the same input places the same way")

    -- Nothing moves when no move would lower the busiest lane.
    local even = {
        {name = "x", owner = 1, cost = 10, movable = anywhere},
        {name = "y", owner = 2, cost = 10, movable = anywhere},
        {name = "z", owner = 3, cost = 10, movable = anywhere},
    }
    testAssert.deepeq(parallelcheck.balanceLowering(even, 3), {x = 1, y = 2, z = 3})
    -- A module whose lane may not take it stays, however heavy its owner is.
    local pinned = {
        {name = "p", owner = 1, cost = 100, movable = {}},
        {name = "q", owner = 1, cost = 100, movable = {false, false}},
    }
    testAssert.deepeq(parallelcheck.balanceLowering(pinned, 2), {p = 1, q = 1})
end

-- A checked session over `sources` ({name: {path, reads}}), counting the
-- interfaces it has to make.
local function keyedSession(sources)
    local types = require("nupp.compiler.types")
    local session = {made = {}}
    session.project = {
        projectIndex = function()
            return {modules = {}}
        end,
        moduleSemantic = function(name)
            session.made[#session.made + 1] = name
            return {interface = {type = name == "pieces.declared" and types.boolean or types.number}}
        end,
        modulePath = function(name)
            return sources[name] and sources[name].path
        end,
        moduleReads = function(path)
            for _, source in pairs(sources) do
                if source.path == path then
                    return source.reads
                end
            end
            error("no module at " .. tostring(path))
        end,
        fileText = function(path)
            return path
        end,
        projectDependencies = function()
            return {}
        end,
        externalInputs = function()
            return {}
        end,
    }

    return session
end

-- What the coordinator keys cold pieces by is the same whether it checks
-- what the workers' checks read itself or takes the workers' facts for it,
-- and it then checks none of it.
function M.coldPieceKeysTakeWhatWorkersReadFromTheWorkers()
    local piecestore = require("nupp.core.piecestore")
    local digest = fingerprint.contentDigest(true)
    local sources = {
        ["pieces.alpha"] = {path = "=alpha.nupp", reads = {}},
        ["pieces.beta"] = {path = "=beta.nupp", reads = {"pieces.alpha", "pieces.declared", "T"}},
        ["pieces.main"] = {path = "=main.nupp", reads = {"pieces.beta", "pieces.declared"}},
        ["pieces.declared"] = {path = "=declared.nupp", reads = {"pieces.inner"}},
        ["pieces.inner"] = {path = "=inner.nupp", reads = {}},
    }
    local plan = {}
    for _, name in ipairs({"pieces.alpha", "pieces.beta", "pieces.main"}) do
        plan[#plan + 1] = {name = name, path = sources[name].path, source = sources[name].path}
    end
    -- Beta and main are checked on different lanes; both read the declaration.
    local owners = {["pieces.alpha"] = 1, ["pieces.beta"] = 1, ["pieces.main"] = 2}
    local lanes = {keyedSession(sources), keyedSession(sources)}
    local records, checked = {}, {}
    for _, module in ipairs(plan) do
        local facts = piecestore.checkedFacts(lanes[owners[module.name]].project)(module.name, module.path)
        facts.source = digest(module.path)
        records[module.name], checked[module.name] = {keyFacts = facts}, facts
    end
    local asked = {}

    local function request(requests)
        local answers = {}
        for lane, work in pairs(requests) do
            testAssert.eq(work.kind, "read-facts")
            local facts = {}
            local of = piecestore.checkedFacts(lanes[lane].project)
            for _, name in ipairs(work.names) do
                asked[#asked + 1] = lane .. " " .. name
                local found = of(name, lanes[lane].project.modulePath(name))
                facts[name] = {interface = found.interface, interfaceKey = found.interfaceKey, reads = found.reads}
            end
            answers[lane] = {ok = true, facts = facts}
        end

        return answers
    end

    local read = parallelcheck.readFacts(plan, records, owners, request)
    table.sort(asked)
    testAssert.deepeq(
        asked,
        {"1 T", "1 pieces.declared", "1 pieces.inner", "2 pieces.declared", "2 pieces.inner"},
        "each lane is asked what its checks read and the carried modules do not hold"
    )
    testAssert.deepeq(read["pieces.inner"].reads, {})
    testAssert.eq(read["T"].reads, nil, "a name that resolves to no module has only an interface")

    -- A test runtime need not be an installed compiler, which names the
    -- producer pieces are kept under.
    local identity = fingerprint.coreCompilerIdentity
    fingerprint.coreCompilerIdentity = function()
        return identity() or "core\0test"
    end

    local function keys(read)
        local coordinator = keyedSession(sources)
        local observed = assert(
            piecestore.observe(ROOT, coordinator.project, plan, true, checked, read),
            "this host keeps pieces"
        )
        local catalog = {modules = plan, entry = #plan - 1, cyclic = {}}
        local store = assert(piecestore.open(ROOT, catalog, observed))
        local made = {}
        for index = 1, #plan do
            made[index] = assert(store.key(index))
        end
        local images = {}
        for _, name in ipairs({"pieces.declared", "pieces.inner", "T"}) do
            images[name] = store.interfaceKey(name) or false
        end

        return made, images, coordinator.made
    end

    local oldKeys, oldImages, oldMade = keys(nil)
    local newKeys, newImages, newMade = keys(read)
    fingerprint.coreCompilerIdentity = identity
    testAssert.gt(#oldMade, 0, "without the workers' facts the coordinator makes interfaces")
    testAssert.deepeq(newKeys, oldKeys, "the piece keys are the same bytes")
    -- An image carries the type identities its session minted, so its key
    -- can differ; the digest the piece key reads cannot.
    for name, key in pairs(oldImages) do
        testAssert.eq(newImages[name] ~= false, key ~= false, "an image is kept for " .. name)
    end
    testAssert.deepeq(newMade, {}, "the coordinator makes no interface")

    -- A name two lanes answer differently is left for the coordinator.
    local differing = request
    request = function(requests)
        local answers = differing(requests)
        if answers[2] and answers[2].facts["pieces.declared"] then
            answers[2].facts["pieces.declared"].interface = "other"
        end

        return answers
    end
    asked = {}
    local split = parallelcheck.readFacts(plan, records, owners, request)
    testAssert.eq(split["pieces.declared"], nil)
    testAssert.deepeq(split["pieces.inner"].reads, {})
end

function M.parallelChecksMatchSerialRecordsAndDiagnosticsAcrossSchedules()
    local directory = tempProject(true)
    local serialCode, serialReport, serialState = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(serialCode, 1, "the fixture reports its authored errors")
    testAssert.eq(serialReport.timing.parallel.mode, "serial", "one requested worker")

    for _, run in ipairs({{jobs = "2", seed = "17"}, {jobs = "3", seed = "83"}}) do
        local code, report, state = coldCheck(directory, {
            NUPP_CHECK_JOBS = run.jobs,
            NUPP_TEST_PARALLEL_CHECK_RANDOM_SEED = run.seed,
        })
        testAssert.eq(code, serialCode, "parallel exit status")
        testAssert.eq(stable(report.diagnostics), stable(serialReport.diagnostics), "parallel diagnostics")
        testAssert.eq(state, serialState, "parallel check records")
        testAssert.eq(report.timing.parallel.mode, "parallel", "parallel timing mode")
        testAssert.eq(report.timing.parallel.workers, tonumber(run.jobs), "parallel worker count")
        testAssert.eq(report.timing.parallel.retries, 0, "healthy workers are not retried")
    end

    assert(os.remove(directory, true))
end

-- base-passes: checks the lexer against the previous loader for imports and deprecation
-- metadata
function M.headersAndBuildsReadTheSameLiteralNames()
    local parser = require("nupp.compiler.syntax.parser")
    local header = require("nupp.compiler.project.header")
    local moduleobject = require("nupp.tools.build.moduleobject")
    local path = "reader.nupp"
    local parsed = parser.parse(
        [==[
module reader
local direct = require(`app.direct`)
local other = _G.require(`app.other`)
local escaped = require("app\x2eescaped")
local block = require([=[
app.block]=])
@deprecated(replacement = `reader.current`)
export function legacy(): integer return 1 end
]==],
        path
    )
    testAssert.eq(#parsed.errors, 0)
    local info = header.of(path, "reader", parsed)
    testAssert.eq(table.concat(info.dependencies, ","), "app.block,app.direct,app.escaped")
    testAssert.eq(info.declarations[1].deprecated.replacement, "reader.current")
    local index = {declaredModules = {["app.other"] = true}}
    local emitted = moduleobject.emit(path, parsed, info, index)
    testAssert.eq(table.concat(emitted.dependencies, ","), "app.block,app.direct,app.escaped,app.other")
end

function M.builtinReadsOrderTheirImplementations()
    local parser = require("nupp.compiler.syntax.parser")
    local header = require("nupp.compiler.project.header")
    local moduleobject = require("nupp.tools.build.moduleobject")
    local path = "builtins.nupp"
    local parsed = parser.parse(
        [[
module builtins
local checked = assert(true)
local values: table.Array<integer>?
local os = require("os")
]],
        path
    )
    assert(#parsed.errors == 0)
    local supported = {["nupp.runtime.standardos"] = false}
    local emitted = moduleobject.emit(path, parsed, header.of(path, "builtins", parsed), {supportedModules = supported})
    local dependencies = {}
    for _, name in ipairs(emitted.dependencies) do
        dependencies[name] = true
    end
    assert(dependencies.assert, "an ordinary assert can check the module implementing the builtin")
    assert(dependencies["nupp.runtime.standardtable"], "a qualified builtin type can check its implementation")
    assert(dependencies["nupp.array.internal.api"], "the implementation can check its projected namespace")
    assert(not dependencies["nupp.runtime.standardos"], "an unsupported implementation must be omitted")
end

function M.deprecationDiagnosticsKeepTheDeclarationLocation()
    local directory = os.tmpname()
    os.remove(directory)
    write(directory .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(
        directory .. "/src/library.nupp",
        [[
module library
@deprecated(replacement = "library.current")
export function legacy(): integer return 1 end
]]
    )
    write(
        directory .. "/src/reader.nupp",
        [[
module reader
const library = require("library")
export function read(): integer return library.legacy() end
]]
    )
    local serialCode, serial = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    local parallelCode, parallel = coldCheck(directory, {NUPP_CHECK_JOBS = "2"})
    testAssert.eq(serialCode, 0, "serial check")
    testAssert.eq(parallelCode, 0, "parallel check")
    testAssert.eq(parallel.timing.parallel.mode, "parallel", "checks ran in workers")
    testAssert.eq(#serial.diagnostics, 1, "one deprecation warning")
    testAssert.eq(serial.diagnostics[1].related[1].file, "src/library.nupp", "declaration is linked")
    testAssert.eq(
        stable(parallel.diagnostics),
        stable(serial.diagnostics),
        "worker diagnostics keep the declaration location"
    )
    assert(os.remove(directory, true))
end

function M.projectAnnotationUsesOrderTheirDefinitions()
    local parser = require("nupp.compiler.syntax.parser")
    local header = require("nupp.compiler.project.header")
    local moduleobject = require("nupp.tools.build.moduleobject")
    local definitions = [[
@annotation(targets = {"field"})
export record observed
    enabled: boolean
end
]]
    local reader = [[
export record Reader
    @observed(enabled = true)
    value: string
end
]]

    local function emit(name, source)
        local path = name .. ".nupp"
        local parsed = parser.parse("module " .. name .. "\n" .. source, path)
        assert(#parsed.errors == 0)

        return moduleobject.emit(path, parsed, header.of(path, name, parsed), {})
    end

    local linked = moduleobject.link({emit("reader", reader), emit("schema", definitions)})
    assert(table.concat(linked.components[1], ",") == "schema.nupp")
    assert(table.concat(linked.components[2], ",") == "reader.nupp")
    assert(linked.dependencies[2][1] == 1)

    local declaration = emit("reader", reader)
    declaration.path = "dependency/reader.nupp"
    local caller = emit("caller", 'local reader = require("reader")')
    linked = moduleobject.link({caller, declaration, emit("schema", definitions)}, {[declaration.path] = true})
    assert(#linked.components == 2)
    assert(table.concat(linked.components[1], ",") == "schema.nupp")
    assert(table.concat(linked.components[2], ",") == "caller.nupp")
    assert(linked.dependencies[2][1] == 1)
end

function M.retainedWorkersSeeUnqueuedHeadersBeforeChecking()
    local moduleobject = require("nupp.tools.build.moduleobject")
    local temporary = require("helpers.tempproject")
    local incremental = require("nupp.compiler.project.incremental")
    local digest = fingerprint.contentDigest(true)
    local source = "module edited\nexport const value = 42\n"
    local root = temporary.create({
        ["src/edited.nupp"] = source,
        ["src/other.nupp"] = "module other\nexport const old = 1\n",
    })
    local ok, err = pcall(function()
        local function session(readOnly)
            return incremental.new(root, {
                cache = true,
                cacheReadOnly = readOnly,
                nativeCompilerServices = false,
                config = {include = {"src"}, build = {outDir = "build"}},
            })
        end

        local coordinator = session(false)
        local edited = assert(coordinator.modulePath("edited"))
        local other = assert(coordinator.modulePath("other"))
        local object = {path = edited, sourceHash = digest(source), header = coordinator.projectHeader(edited)}
        local sources = {[edited] = {}}
        local stale = {path = edited, sourceHash = digest("stale"), header = object.header}
        local rejected = moduleobject.prepareHeaders(coordinator, {stale}, sources, true)
        testAssert.eq(rejected, nil)
        testAssert.eq(session(true).cachedHeader(other), nil, "a failed scan publishes nothing")
        local sent = assert(moduleobject.prepareHeaders(coordinator, {object}, sources, true))
        testAssert.eq(#sent, 1, "only the queued module crosses the worker channel")
        testAssert.eq(sources[edited].hash, digest(source))

        local worker = session(true)
        testAssert.eq(worker.modulePath("other"), other)
        testAssert.eq(worker.q.stats.parse or 0, 0, "resolving a saved interface needs no fresh parses")
        temporary.write(other, "module other\nexport const changed = 2\n")
        local later = session(true)
        testAssert.eq(later.cachedHeader(other), nil, "an edit invalidates the saved header")
        testAssert.eq(later.modulePath("other"), other)
        testAssert.eq(later.q.stats.parse, 1, "only the edited file needs parsing")
    end)
    os.remove(root, true)
    assert(ok, err)
end

function M.retainedModulesCarryDependenciesBetweenQueuedModules()
    local keptcatalog = require("nupp.core.keptcatalog")
    local moduleobject = require("nupp.tools.build.moduleobject")
    local objects = {
        {path = "consumer.nupp", moduleName = "consumer", dependencies = {}},
        {path = "provider.nupp", moduleName = "provider", dependencies = {}},
        {path = "factory.nupp", moduleName = "factory", dependencies = {}},
    }
    local record = {
        modules = {
            {name = "consumer", path = "consumer.nupp", reads = {"bridge"}, deps = {}, initializers = {"factory"}},
            {name = "bridge", path = "bridge.nupp", reads = {"outside"}, deps = {}},
            {name = "provider", path = "provider.nupp", reads = {}, deps = {}},
            {name = "factory", path = "factory.nupp", reads = {}, deps = {}},
        },
        outside = {
            outside = {
                name = "outside",
                path = "outside.nupp",
                reads = {},
                deps = {{name = "moduleCallGuarantee", key = "provider\0read"}},
            },
        },
    }
    local dependencyOnly = {}
    keptcatalog.addCheckedDependencies(record, objects, dependencyOnly)
    local linked = moduleobject.link(objects, dependencyOnly)
    testAssert.eq(#linked.components, 3)
    testAssert.eq(linked.components[1][1], "factory.nupp")
    testAssert.eq(linked.components[2][1], "provider.nupp")
    testAssert.eq(linked.components[3][1], "consumer.nupp")
    testAssert.eq(linked.dependencies[3][1], 1)
    testAssert.eq(linked.dependencies[3][2], 2)
end

function M.documentedRaiseDependenciesFollowParsedAdjacentTags()
    local parser = require("nupp.compiler.syntax.parser")
    local header = require("nupp.compiler.project.header")
    local moduleobject = require("nupp.tools.build.moduleobject")
    local samples = {
        {
            [[export interface Reader
 --- @raises documented.errors.Problem when invalid
 read: function(self): string
end]],
            true
        },
        {[[--- @raises documented.errors.Problem when invalid
export function read(): string return '' end]], true},
        {
            [[local record Reader
 --- @raises documented.errors.Problem when invalid
 function read(self): string return '' end
end]],
            true
        },
        {[[local record Reader
 --- @raises documented.errors.Problem when invalid
 constructor(self) end
end]], true},
        {[[--- @raises documented.errors.Problem when invalid
local read: function(): string]], true},
        {
            [[--- ```text
--- @raises documented.errors.Problem when invalid
--- ```
export function read(): string return '' end]],
            false
        },
        {[[--- @raises documented.errors.Problem when invalid

export function read(): string return '' end]], false},
        {[[--- @raises documented..errors.Problem when invalid
export function read(): string return '' end]], false},
    }
    samples[#samples + 1] = {"--- @raises documented.errors.Problem when invalid\ncdef function read(): int32", true,}
    samples[
        #samples + 1
    ] = {"--- @raises documented.errors.Problem when invalid\nlocal read: function(): string, other: string", false,}
    for at, sample in ipairs(samples) do
        local parsed = parser.parse('module documented.api\n' .. sample[1] .. '\n', 'api.nupp')
        assert(#parsed.errors == 0, 'parse ' .. at)
        local index = {declaredModules = {['documented.errors'] = true, ['documented.api'] = true}}
        local emitted = moduleobject.emit('api.nupp', parsed, header.of('api.nupp', 'documented.api', parsed), index)
        assert(
            (#emitted.dependencies == 1 and emitted.dependencies[1] == 'documented.errors') == sample[2],
            at .. ':' .. table.concat(emitted.dependencies, ',')
        )
    end
end

function M.documentedRaiseTypesOrderTheirDeclaringModules()
    local directory = os.tmpname()
    os.remove(directory)
    write(directory .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(
        directory .. "/src/documented/errors.nupp",
        [[
module documented.errors
export record Problem
    message: string
end
]]
    )
    write(
        directory .. "/src/documented/api.nupp",
        [[
module documented.api
export interface Reader
    --- Reads the next value.
    --- @raises documented.errors.Problem when the input is invalid
    read: function(self): string
end
]]
    )
    local serialCode, serialReport, serialState = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(serialCode, 0, "serial documented type")
    local code, report, state = coldCheck(directory, {
        NUPP_CHECK_JOBS = "2",
        NUPP_TEST_PARALLEL_CHECK_RANDOM_SEED = "17",
    })
    testAssert.eq(code, serialCode, "parallel documented type")
    testAssert.eq(stable(report.diagnostics), stable(serialReport.diagnostics), "documented type diagnostics")
    testAssert.eq(state, serialState, "documented type records")
    testAssert.eq(report.timing.parallel.mode, "parallel", "documentation contributes a dependency")
    assert(os.remove(directory, true))
end

-- Checking a module whose effects need a feature runtime stages that runtime's
-- carried source, and from then on the name resolves to the staged file. Workers
-- check with nothing staged, so every record that names such a module was taken
-- before the move and validated after it: the fingerprint has to say both are the
-- same carried module or the coordinator checks the project a second time.
function M.recordsNamingStagedStandardModulesAreReused()
    local directory = os.tmpname()
    os.remove(directory)
    write(directory .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(
        directory .. "/src/clock.nupp",
        [[
local files = require("io.http")
local time = require("coroutine")

local function stamp(path: string): number
    if files.file(path) ~= nil then
        return os.monotonic()
    end
    return 0
end

return {stamp = stamp}
]]
    )
    for index = 1, 6 do
        write(
            directory .. ("/src/user%d.nupp"):format(index),
            (
                [[
local clock = require("clock")
local files = require("io.http")
local time = require("coroutine")

local function value(path: string): number
    local exists = files.file(path) ~= nil and 1 or 0
    return clock.stamp(path) + os.monotonic() + exists + %d
end

local function described(info: files.FileBody?): boolean
    return info ~= nil
end

return {value = value, described = described}
]]
            ):format(index)
        )
    end

    local serialCode, _, serialState = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(serialCode, 0, "serial fixture")
    local code, report, state = coldCheck(directory, {NUPP_CHECK_JOBS = "2"})
    testAssert.eq(code, 0, "parallel exit status")
    testAssert.eq(report.timing.parallel.mode, "parallel", "parallel timing mode")
    testAssert.eq(report.timing.parallel.rechecked, 0, "worker records survive validation")
    testAssert.eq(state, serialState, "parallel check records")

    assert(os.remove(directory, true))
end

-- Staging a runtime's carried source checks the modules that name it again, from
-- the same parse. A call's destination stored on the tree by the first check named
-- that check's copy of a standard type, and the second check's copy of the callee
-- could not unify with it: serially, `newBus()` into a `MessageBus<integer>`
-- field lost its binder, while a worker, which stages nothing, inferred it.
function M.aStandardGenericFillsAFieldInEitherSchedule()
    local directory = os.tmpname()
    os.remove(directory)
    write(directory .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(
        directory .. "/src/world.nupp",
        [[
const {type MessageBus} = require("events")
local events = require("events")
local files = require("io.http")

local record World
    bus: MessageBus<integer>
end

local function newWorld(): World
    local world = World(bus = events.MessageBus())
    world.bus = events.MessageBus()
    return world
end

local function fresh(): MessageBus<integer>
    return events.MessageBus()
end

local function count(path: string): integer
    return files.file(path) ~= nil and newWorld().bus:count() or fresh():count()
end

return {count = count}
]]
    )
    for index = 1, 4 do
        write(
            directory .. ("/src/user%d.nupp"):format(index),
            (
                [[
local world = require("world")
local files = require("io.http")

local function value(path: string): integer
    return world.count(path) + (files.file(path) ~= nil and %d or 0)
end

return {value = value}
]]
            ):format(index)
        )
    end

    local serialCode, serialReport = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(stable(serialReport.diagnostics), stable({}), "serial diagnostics")
    testAssert.eq(serialCode, 0, "serial fixture")
    local code, report = coldCheck(directory, {NUPP_CHECK_JOBS = "2"})
    testAssert.eq(code, 0, "parallel exit status")
    testAssert.eq(stable(report.diagnostics), stable(serialReport.diagnostics), "parallel diagnostics")

    assert(os.remove(directory, true))
end

-- Checking an `@annotation` declaration registers it with the environment rather
-- than exporting it. A worker that imports the declaring module instead of checking
-- it must still know the annotation, or every application it checks is unknown and
-- the coordinator caches that answer for the next warm check to repeat.
function M.projectAnnotationsReachEveryWorker()
    local directory = os.tmpname()
    os.remove(directory)
    write(directory .. "/nupp.lua", 'return {include = {"src"}}\n')
    write(
        directory .. "/src/lib/ann.nupp",
        [[
module lib.ann

@annotation(targets = {"record", "struct"})
export record tag
    name: string?
end

export function noop(): nil
end
]]
    )
    for index = 1, 6 do
        local explicit = index % 2 == 0
        write(
            directory .. ("/src/use%d.nupp"):format(index),
            (
                [[
%s

@tag(name = "x")
local record Marked%d
    value: number = 0
end

local function make(): number
    %s
    local marked = Marked%d(value = 1)
    return marked.value
end

return {make = make}
]]
            ):format(explicit and 'const ann = require("lib.ann")' or "", index, explicit and "ann.noop()" or "", index)
        )
    end
    write(
        directory .. "/src/lib/view.nupp",
        [[
module lib.view
@tag(name = "via module")
local record View
    value: number
end
export function value(): number
    return View(value = 42).value
end
]]
    )
    write(
        directory .. "/src/useview.nupp",
        [[
module useview
const View = require("lib.view")
export function read(): number
    return View.value()
end
]]
    )

    local serialCode, serialReport, serialState = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(serialCode, 0, "serial fixture: " .. json.encode(serialReport.diagnostics))
    local code, report, state = coldCheck(directory, {NUPP_CHECK_JOBS = "4"})
    testAssert.eq(report.timing.parallel.mode, "parallel", "parallel timing mode")
    testAssert.eq(#report.diagnostics, 0, "parallel diagnostics: " .. json.encode(report.diagnostics))
    testAssert.eq(code, 0, "parallel exit status")
    testAssert.eq(state, serialState, "parallel check records")
    local warmCode, warmOutput = process.capture({NUPP, "check", "--json"}, {cwd = directory})
    testAssert.eq(warmCode, 0, "the warm check reuses clean records: " .. warmOutput)

    assert(os.remove(directory, true))
end

-- A build generates in the worker that checked, so what a parallel build writes has
-- to be what the serial build writes, byte for byte.
function M.parallelBuildsWriteWhatSerialBuildsWrite()
    local directory = tempProject(false)
    local serialCode, serialReport, serialOutputs, serialState = coldBuild(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(serialCode, 0, "serial build: " .. json.encode(serialReport.diagnostics))
    local code, report, outputs, state = coldBuild(directory, {NUPP_CHECK_JOBS = "3"})
    testAssert.eq(code, 0, "parallel build: " .. json.encode(report.diagnostics))
    testAssert.eq(report.timing.parallel.mode, "parallel", "parallel timing mode")
    testAssert.eq(report.timing.parallel.rechecked, 0, "worker records survive validation")
    testAssert.eq(outputs, serialOutputs, "build outputs")
    testAssert.eq(state, serialState, "build state")

    assert(os.remove(directory, true))
end

function M.workerAndInterfaceFailuresFallBackWithoutPublishingPartialState()
    local directory = tempProject(false)
    local serialCode, _, serialState = coldCheck(directory, {NUPP_CHECK_JOBS = "1"})
    testAssert.eq(serialCode, 0, "serial fixture")

    -- `exit` stops a worker before the scan, `hang` outlives the request deadline,
    -- `interface` damages every interface a worker sends so the consumer's decode
    -- refuses it, and `crash` stops a worker in every check, restarted or not.
    for _, failure in ipairs({"exit", "hang", "interface", "crash"}) do
        local code, report, state = coldCheck(directory, {
            NUPP_CHECK_JOBS = "2",
            NUPP_TEST_PARALLEL_CHECK_FAILURE = failure,
        })
        testAssert.eq(code, 0, failure .. " fallback exit status")
        testAssert.eq(report.timing.parallel.mode, "serial-fallback", failure .. " fell back")
        testAssert.eq(state, serialState, failure .. " fallback records")
        if failure == "hang" then
            local reason = report.timing.parallel.reason
            assert(reason:find("kind=scan", 1, true), "timeout identifies request kind")
            assert(reason:find("sourceBytes=", 1, true), "timeout identifies source volume")
            assert(reason:find("encodedBytes=", 1, true), "timeout identifies wire volume")
            assert(reason:find("elapsedMs=", 1, true), "timeout records elapsed time")
            assert(reason:find("paths=", 1, true), "timeout identifies assigned paths")
        end
        if failure == "crash" then
            assert(report.timing.parallel.retries >= 1, "a crashed worker was restarted before falling back")
        end
    end

    -- One worker stopping mid-check is restarted, and the run stays parallel.
    local code, report, state = coldCheck(directory, {
        NUPP_CHECK_JOBS = "2",
        NUPP_TEST_PARALLEL_CHECK_FAILURE = "crash-once",
    })
    testAssert.eq(code, 0, "restarted worker exit status")
    testAssert.eq(report.timing.parallel.mode, "parallel", "a restarted worker keeps the check parallel")
    testAssert.eq(report.timing.parallel.retries, 1, "the stopped worker was retried once")
    testAssert.eq(state, serialState, "restarted worker records")

    assert(os.remove(directory, true))
end

-- A worker asks, for each library a checked module may load, whether the
-- build can carry it, and that reads everything the library reaches. The
-- answers it has are kept by library, so libraries that reach the same ones
-- read them once, and each answer is the one a lone question gets.
function M.aLibraryAModuleMayLoadIsReadOnceForEveryModuleThatReachesIt()
    local guestbuild = require("nupp.core.guestbuild")
    local parser = require("nupp.compiler.syntax.parser")
    local directory = os.tmpname()
    assert(os.remove(directory))
    -- `good` and `shared` reach each other; `bad` reaches them and a host
    -- module nothing answers, and `viabad` reaches `bad`.
    write(directory .. "/src/lib/good.nupp", 'local shared = require("lib.shared")\nreturn {}\n')
    write(directory .. "/src/lib/shared.nupp", 'local good = require("lib.good")\nreturn {}\n')
    write(
        directory .. "/src/lib/bad.nupp",
        'local shared = require("lib.shared")\nlocal host = require("nupp.vm.nohostanswersthis")\nreturn {}\n'
    )
    write(directory .. "/src/lib/viabad.nupp", 'local bad = require("lib.bad")\nreturn {}\n')
    write(directory .. "/src/lib/other.nupp", 'local shared = require("lib.shared")\nreturn {}\n')

    local function reached(names, known)
        local source = "-- @requires-dynamically " .. names .. "\nreturn {}\n"
        local parsed = parser.parse(source, directory .. "/src/asks.nupp")
        testAssert.eq(#parsed.errors, 0)

        return table.concat(
            guestbuild.retainedRequests(directory, {parsed = parsed}, "src/asks", true, false, {}, known),
            " "
        )
    end

    for _, names in ipairs({
        "lib.good, lib.bad, lib.viabad, lib.other",
        "lib.bad, lib.good, lib.other, lib.viabad",
        "lib.viabad, lib.other, lib.shared, lib.bad",
        "lib.shared, lib.viabad",
    }) do
        local alone = {}
        for name in names:gmatch("[%w%.]+") do
            local found = reached(name, {})
            if found ~= "" then
                alone[#alone + 1] = found
            end
        end
        local known = {}
        testAssert.eq(reached(names, known), table.concat(alone, " "), names)
        testAssert.eq(reached(names, known), table.concat(alone, " "), names .. " again")
    end

    local known = {}
    testAssert.eq(reached("lib.bad", known), "")
    testAssert.eq(known["src/lib/bad"], false)
    testAssert.eq(known["src/lib/shared"], nil, "an answer that leaned on the library being read is not kept")
    testAssert.eq(reached("lib.other", known), "src/lib/other")
    testAssert.eq(known["src/lib/shared"], true)
    testAssert.eq(known["src/lib/good"], true)
    -- What is known is not read again.
    assert(os.remove(directory .. "/src/lib/shared.nupp"))
    assert(os.remove(directory .. "/src/lib/good.nupp"))
    write(directory .. "/src/lib/third.nupp", 'local shared = require("lib.shared")\nreturn {}\n')
    testAssert.eq(reached("lib.third, lib.viabad", known), "src/lib/third")

    assert(os.remove(directory, true))
end

function M.anInterruptedCheckLeavesNoWorkers()
    if package.config:sub(1, 1) == "\\" then
        return
    end

    -- No `--`: dash, which is /bin/sh on Linux, reads it as a pid and refuses
    -- the call. A negative pid after the signal already names a process group.
    local function kill(signal, pid)
        return os.execute(("kill -%d %d 2>/dev/null"):format(signal, pid))
    end

    local lookup = assert(io.popen("command -v perl"))
    local perl = lookup:read("*l")
    lookup:close()
    if not perl or perl == "" then
        return
    end
    local directory = tempProject(false)
    local pidFile = directory .. "/workers.pid"
    local activeFile = directory .. "/active.pid"
    local child = assert(
        process.startIsolated(
            {
                perl,
                "-MPOSIX=:signal_h",
                "-e",
                '$SIG{INT}="DEFAULT"; my $s=POSIX::SigSet->new(SIGINT); '
                .. "sigprocmask(SIG_UNBLOCK,$s); POSIX::setpgid(0,0); exec @ARGV;",
                NUPP,
                "check",
                "--quiet",
            },
            {
                cwd = directory,
                env = {
                    NUPP_CHECK_JOBS = "2",
                    NUPP_PARALLEL_CHECK_TRACE = "1",
                    NUPP_TEST_PARALLEL_CHECK_PAUSE_MS = "1000",
                    NUPP_TEST_PARALLEL_CHECK_ACTIVE_FILE = activeFile,
                    NUPP_TEST_PARALLEL_CHECK_PID_FILE = pidFile,
                },
            }
        )
    )
    -- Generous: the waits end as soon as the workers are up, and a loaded host can
    -- take several seconds to start two compilers.
    local deadline = os.monotonic() + 60000
    local pids = workerPids(pidFile)
    while countKeys(pids) < 2 do
        assert(os.monotonic() < deadline, "parallel workers did not start")
        time.sleep(10)
        pids = workerPids(pidFile)
    end
    while next(workerPids(activeFile)) == nil do
        assert(os.monotonic() < deadline, "parallel workers did not begin a request")
        time.sleep(10)
    end
    testAssert.eq(kill(2, -child.pid), 0, "send SIGINT")
    local exit = child:wait()
    local said = ""
    while true do
        local chunk = child.stderr:poll()
        if chunk == nil then
            break
        end
        said = said .. chunk
    end
    child:close()
    assert(
        not (not exit.killed and not exit.timedout and exit.exitcode == 0),
        (
            "the interrupted check did not stop: code=%s killed=%s timedOut=%s"
        ):format(tostring(exit.exitcode), tostring(exit.killed), tostring(exit.timedout)) .. " output=" .. said
    )

    deadline = os.monotonic() + 60000
    for pid in pairs(pids) do
        while kill(0, pid) == 0 and os.monotonic() < deadline do
            time.sleep(10)
        end
        assert(kill(0, pid) ~= 0, "parallel worker survived its interrupted parent: " .. tostring(pid))
    end

    assert(os.remove(directory, true))
end

return M
