-- The module chunks kept across processes (nupp.runtime.chunkfiles,
-- moduleEntry and moduleDirectory; nupp.compiler.vm.corechunk, keptModule): an
-- entry names the module's text, checkout and settings, and a kept chunk is
-- answered only while the record of what its check read holds and its seal is
-- this user's.
local test = require("assert")
local chunkfiles = require("nupp.runtime.chunkfiles")
local fs = require("nupp.compiler.fs")
local corechunk = require("nupp.compiler.vm.corechunk")
local scratchdir = require("tests.helpers.scratchdir")
local withVariables = require("tests.helpers.variables").with

local M = {}

-- The runner has this process check module instances in the project
-- (`useEnvironment`), which keeps nothing. This suite checks them as a fresh
-- process does, and puts the project back after. Once for the suite: every
-- switch drops the checking session, and a new one holds almost 2 GB.
local project = nil

function M.beforeAll()
    project = corechunk.environmentInUse()
    corechunk.useEnvironment(nil)
end

function M.afterAll()
    corechunk.useEnvironment(project)
    collectgarbage()
end

local TEXT = "export function one(): integer return 1 end\n"

local function entry(text, relative)
    return chunkfiles.moduleEntry(
        "/checkout",
        relative or "src/nupp/example.nupp",
        "@src/nupp/example.nupp",
        "nupp.example",
        text
    )
end

function M.anEntryNamesTheTextAndTheSettings()
    withVariables({NUPP_FRAME_ARRAYS = false}, function(calls)
        local kept = assert(entry(TEXT), "a checkout's own module may be kept")
        test.eq(entry(TEXT), kept, "the same text names the same entry")
        test.ne(entry((TEXT:gsub("return 1", "return 2"))), kept, "an edit names another")
        calls.setenv("NUPP_FRAME_ARRAYS", "0", 1)
        test.ne(entry(TEXT), kept, "a setting a compile reads names another")
    end)
end

function M.anEntryNamesTheTaskStacksSetting()
    withVariables({NUPP_FRAME_ARRAYS = false, NUPP_TASK_STACKS = false}, function(calls)
        local kept = assert(entry(TEXT), "a checkout's own module may be kept")
        calls.setenv("NUPP_TASK_STACKS", "0", 1)
        test.ne(entry(TEXT), kept, "keeping long arrays on the heap names another")
    end)
end

function M.onlyTheCheckoutsOwnSourceIsKept()
    test.eq(entry(TEXT, "tests/fixtures/example.nupp"), nil, "a module outside src/ is not kept")
end

function M.theDirectoryIsTheCheckoutsUnlessNamedOrTurnedOff()
    withVariables({[chunkfiles.MODULE_VARIABLE] = false, [chunkfiles.DISABLE_VARIABLE] = false}, function(calls)
        test.eq(chunkfiles.moduleDirectory("/checkout"), "/checkout/build/cache/modules")
        calls.setenv(chunkfiles.MODULE_VARIABLE, "/elsewhere", 1)
        test.eq(chunkfiles.moduleDirectory("/checkout"), "/elsewhere")
        calls.setenv(chunkfiles.DISABLE_VARIABLE, "0", 1)
        test.eq(chunkfiles.moduleDirectory("/checkout"), nil, "turned off, nothing is kept")
    end)
end

-- A file that finds its neighbors by the name it was loaded under gets the name of
-- this load, not that of an earlier one kept for the same file.
function M.aFileLoadedByTwoPathsKeepsAChunkForEach()
    local root = assert(os.getenv("NUPP_COMPILER_ROOT"))
    local relative = "build/chunknames-" .. fs.stagingSuffix()
    local absolute = root .. "/" .. relative
    fs.mkdir(absolute .. "/cache")
    assert(fs.writeFile(absolute .. "/named.lua", 'return debug.getinfo(1, "S").source\n'))
    withVariables({[chunkfiles.CACHE_VARIABLE] = absolute .. "/cache", [chunkfiles.VARIABLE] = false}, function()
        for _ = 1, 2 do
            test.eq(dofile(relative .. "/named.lua"), "@" .. relative .. "/named.lua")
            test.eq(dofile(absolute .. "/named.lua"), "@" .. absolute .. "/named.lua")
        end
        local text = 'return debug.getinfo(1, "S").source'
        for _, name in ipairs({"@first.lua", "@second.lua", "@first.lua"}) do
            test.eq(assert(load(text, name))(), name)
        end
        local kept = 0
        for _ in fs.children(absolute .. "/cache") do
            kept = kept + 1
        end
        test.eq(kept, 4, "one chunk for each name")
    end)
    require("nupp.compiler.process").run({"rm", "-rf", absolute})
end

-- A module of the checkout's own that the core compiles as an instance.
local MODULE = "src/nupp/runtime/chunkfiles.nupp"

-- Compiles MODULE's `text` through the core chunk compiler, keeps it in a fresh
-- directory and calls `body` with what it needs to ask for it again.
local function keptFixture(body, facts, fixture)
    local root = os.getenv("NUPP_COMPILER_ROOT")
    if root == nil or rawget(_G, "__nupp_load_image") ~= nil then
        test.suite.skip("needs the core and its chunk compiler")
    end
    if require("nupp.compiler.project.fingerprint").coreCompilerIdentity() == nil then
        test.suite.skip("needs a core compiler that can name itself")
    end
    local directory = os.tmpname()
    os.remove(directory)
    assert(fs.mkdir(directory))
    local home = directory .. "/home"
    assert(fs.mkdir(home))
    local variables = {NUPP_CACHE_HOME = home}
    local factsPath
    if facts then
        factsPath = directory .. "/catalog-facts"
        assert(fs.writeFile(factsPath, facts))
        variables.NUPP_CORE_RUNTIME_FACTS = factsPath
        variables.NUPP_CORE_SELF_BUILD_TARGET = false
    end
    withVariables(variables, function()
        local relative = fixture and "src/nupp/cachefixture.nupp" or MODULE
        local display = fixture and directory .. "/fixture/" .. relative or relative
        local path = fixture and display or root .. "/" .. relative
        local text = fixture or assert(fs.readFile(path))
        if fixture then
            assert(fs.writeFile(path, text))
        end
        local key = assert(entry(text, relative))
        assert(corechunk.keptModule(directory, path, key, text) == nil)
        local chunk = assert(corechunk.compileModule(text, display, "@" .. display))
        -- What an earlier edit of the module left, which keeping this one drops
        -- (aModuleKeepsOneChunk). Planted rather than compiled: a second compile
        -- of the module doubles what this suite holds in memory.
        local edges = require("nupp.compiler.project.edges")
        assert(fs.mkdir(directory .. "/chunks"))
        assert(fs.writeFile(directory .. "/chunks/" .. edges.contentDigest(path) .. "-stale.buf", "old"))
        corechunk.keepModule(directory, path, key, text, chunk)
        local ran, problem = pcall(body, corechunk, directory, path, key, text, chunk, factsPath, display)
        assert(ran, problem)
    end)
    scratchdir.remove(directory)
end

function M.aChunkCanRecordAnAbsentInterfaceButNotAnImportedOne()
    local incremental = require("nupp.compiler.project.incremental")
    local edges = require("nupp.compiler.project.edges")
    local session = incremental.new(".", {memoryOnly = true, cache = false})
    local reads = {{name = "importedModule", key = "producer"}}
    local record, problem = edges.recordOf(session, "consumer.nupp", "source", reads)
    assert(record, problem)
    test.eq(#record.reads, 1)
    session.importModules({producer = {workspacePath = "producer.nupp"}})
    test.eq(edges.recordOf(session, "consumer.nupp", "source", reads), nil)
end

-- A released compiler is a package's generation. Unnamed there, it matched none of its
-- own caches, and every command it ran started cold.
function M.aCompilerIsNamedByTheDirectoryItIsKeptIn()
    local identity = require("nupp.compiler.project.fingerprint").coreCompilerIdentity
    local generation = ("0a"):rep(32)
    for _, directory in ipairs({"/p/.nupp/core-cli/", "/home/core-seed/"}) do
        withVariables({NUPP_CORE_COMPILER = directory .. generation .. "/compiler.bundle"}, function()
            test.eq(identity(), "core\0" .. generation)
        end)
    end
    -- As the packager names one.
    local package = require("nupp.compiler.hash").digest("a package")
    withVariables({NUPP_CORE_COMPILER = "/opt/nupp/nupp.core/" .. package .. "/nupp.bundle"}, function()
        test.eq(identity(), "core\0" .. package, "a packaged compiler")
    end)
    withVariables({NUPP_CORE_COMPILER = "/opt/nupp/build/nupp.bundle"}, function()
        test.eq(identity(), nil, "a bundle no digest names")
    end)
end

function M.aKeptChunkAnswersWhileItsRecordHolds()
    keptFixture(function(corechunk, directory, path, key, text, chunk)
        local answered = corechunk.keptModule(directory, path, key, text)
        test.eq(answered, chunk, "the kept chunk is answered: " .. tostring(answered == nil and corechunk.lastMiss()))
        local edited = text .. "\n-- edited\n"
        test.eq(corechunk.keptModule(directory, path, key, edited), nil, "other text than the record's misses")
    end)
end

function M.aModuleKeepsOneChunk()
    keptFixture(function(corechunk, directory, path, key, text, chunk)
        local names = {}
        for name in fs.children(directory .. "/chunks") do
            names[#names + 1] = name
        end
        test.eq(#names, 1, "keeping the chunk dropped the module's older one")
        test.eq(corechunk.keptModule(directory, path, key, text), chunk)
    end)
end

function M.keepingAChunkLeavesAnotherProcesssStagingFile()
    keptFixture(function(corechunk, directory, path, key, text, chunk)
        local edges = require("nupp.compiler.project.edges")
        local prefix = directory .. "/chunks/" .. edges.contentDigest(path) .. "-"
        -- What another process keeping the same module has staged but not yet
        -- renamed into place (`fs.writeFile`), beside an older chunk.
        local staged = prefix .. "other.buf.123-456.tmp"
        local stale = prefix .. "older.buf"
        assert(fs.writeFile(staged, "staged"))
        assert(fs.writeFile(stale, "old"))
        corechunk.keepModule(directory, path, key, text, chunk)
        test.eq(fs.exists(stale), false, "keeping the chunk dropped the module's older one")
        test.eq(fs.exists(staged), true, "the other process's staging file is still there")
    end)
end

function M.aRemovedModulesChunkIsGoneAfterTheNextKeep()
    keptFixture(function(corechunk, directory, path, key, text, chunk)
        local edges = require("nupp.compiler.project.edges")
        -- Kept for a file that is then removed, in a directory this process
        -- has not swept yet.
        local swept = directory .. "/later"
        assert(fs.mkdir(swept))
        local gone = directory .. "/gone.nupp"
        assert(fs.writeFile(gone, text))
        local first = directory .. "/first"
        assert(fs.mkdir(first))
        -- The same text's check is kept for the copy too: no second compile,
        -- which would double what this suite holds in memory.
        corechunk.keepModule(first, gone, key, text, chunk)
        local goneFile = edges.contentDigest(gone) .. "-"
        local planted = nil
        for name in fs.children(directory .. "/first/chunks") do
            if name:sub(1, #goneFile) == goneFile then
                planted = name
            end
        end
        assert(planted, "the removed module's chunk was kept")
        assert(fs.mkdir(swept .. "/chunks"))
        assert(
            fs.writeFile(swept .. "/chunks/" .. planted, assert(fs.readFile(directory .. "/first/chunks/" .. planted)))
        )
        os.remove(gone)
        corechunk.keepModule(swept, path, key, text, chunk)
        test.eq(fs.exists(swept .. "/chunks/" .. planted), false, "the removed module's chunk is gone")
        test.eq(corechunk.keptModule(swept, path, key, text), chunk, "the kept module's chunk stays")
    end)
end

-- A chunk names the library of each foreign function it calls, and its text says
-- only the binding's name.
function M.aChunkMissesOnceALibraryResolvesElsewhere()
    keptFixture(function(corechunk, directory, path, key, text, chunk)
        -- Another process's session: this one resolved its libraries already.
        local function afresh()
            corechunk.useEnvironment({})
            corechunk.useEnvironment(nil)
            -- Two sessions at once would double what this suite holds.
            collectgarbage()
        end

        withVariables({NUPP_CRC_LIBRARY = path}, function()
            afresh()
            test.eq(corechunk.keptModule(directory, path, key, text), nil, "another library misses")
            assert(corechunk.lastMiss():find("native libraries", 1, true), corechunk.lastMiss())
        end)
        afresh()
        test.eq(corechunk.keptModule(directory, path, key, text), chunk, "the library it was kept under hits")
    end)
end

function M.aChunkSealedByAnotherUsersKeyIsNotAnswered()
    keptFixture(function(corechunk, directory, path, key, text)
        local other = directory .. "/other-home"
        assert(fs.mkdir(other))
        withVariables({NUPP_CACHE_HOME = other}, function()
            test.eq(corechunk.keptModule(directory, path, key, text), nil, "another key's seal misses")
        end)
    end)
end

function M.aChunkAnswersOnlyForTheRuntimeItWasDerivedFor()
    keptFixture(function(corechunk, directory, path, key, text, chunk)
        withVariables({NUPP_CORE_SELF_BUILD_TARGET = "1"}, function()
            test.eq(corechunk.keptModule(directory, path, key, text), nil, "another runtime's dispatch misses")
        end)
        -- A runtime named only by where it is, as an installed one is.
        withVariables(
            {
                NUPP_CORE_SELF_BUILD_TARGET = false,
                NUPP_CORE_RUNTIME_FACTS = false,
                NUPP_CORE_RUNTIME = directory .. "/runtime"
            },
            function()
                test.eq(corechunk.keptModule(directory, path, key, text), nil, "a runtime without facts misses")
            end
        )
        test.eq(corechunk.keptModule(directory, path, key, text), chunk)
    end)
end

function M.aModuleChunkTracksFactsReplacedAtTheSamePath()
    if not require("nupp.compiler.vm.framearrays").enabled then
        test.suite.skip("needs frame arrays")
    end
    local codec = require("nupp.compiler.project.nativeplaincodec")
    local fixture = [[
export function choose(key: any, left: any, right: any): any
    local values: {any} = {left, right}
    return values[key]
end
]]
    local slot = require("nupp.compiler.vm.corebytecode").coreOnly().FrameGet + 1
    local first = codec.encode({dispatch = {[slot] = "FrameGet"}})
    local second = codec.encode({dispatch = {}})
    keptFixture(
        function(corechunk, directory, path, key, text, chunk, factsPath, display)
            local before = corechunk.captureTarget()
            test.eq(corechunk.keptModule(directory, path, key, text, before), chunk)

            assert(fs.writeFile(factsPath, second))
            local after = corechunk.captureTarget()
            test.eq(corechunk.keptModule(directory, path, key, text, after), nil)
            local compiled = assert(corechunk.compileModule(text, display, "@" .. display, after))
            test(compiled ~= chunk, "FrameGet admission changes the emitted chunk")
            corechunk.keepModule(directory, path, key, text, compiled)
            local kept = corechunk.keptModule(directory, path, key, text, corechunk.captureTarget())
            test(kept == compiled, "the next operation reuses the new chunk: " .. tostring(corechunk.lastMiss()))
        end,
        first,
        fixture
    )
end

return M
