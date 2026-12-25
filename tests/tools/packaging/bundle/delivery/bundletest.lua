local fixture = require("helpers.bundlefixture")
local fs = require("nupp.compiler.fs")
local NUPP = fixture.NUPP
local tempProject = fixture.tempProject
local readFile = fixture.readFile
local run = fixture.run
local MANIFEST = fixture.MANIFEST
local MAIN = fixture.MAIN
local GREET = fixture.GREET
local ROCK_MANIFEST = fixture.ROCK_MANIFEST
local ROCK_MAIN = fixture.ROCK_MAIN
local TINY_ROCKSPEC = fixture.TINY_ROCKSPEC
local STD_MANIFEST = fixture.STD_MANIFEST
local diagnosed = fixture.diagnosed

local test = require("helpers.bundlefixture").test
local EXECUTABLE = require("helpers.bundlefixture").EXECUTABLE
local BUILT = require("helpers.bundlefixture").BUILT

local M = {}

-- The bytes of the program `dir` built: the binary, and on the native core
-- the package directory beside it, which holds its bundle.
local function programBytes(dir)
    local binary = readFile(dir .. BUILT)
    if binary == nil then
        return nil
    end
    local parts = {binary}
    local package = dir .. BUILT .. ".core"
    for _, path in ipairs(fs.listFiles(package)) do
        parts[#parts + 1] = assert(readFile(path), "cannot read packaged file " .. path)
    end

    return table.concat(parts, "\0")
end

-- Moves a built program's executable and sidecars together, preserving the
-- name the Windows bridge uses to find its package selector.
local function copyProgram(dir, destination)
    local executable = assert(BUILT:match("[^/]+$"))
    assert(os.execute(("cp '%s%s' '%s/'"):format(dir, BUILT, destination)) == 0)
    local package = dir .. BUILT .. ".core"
    if os.execute(("test -d '%s'"):format(package)) == 0 then
        assert(os.execute(("cp -R '%s' '%s/'"):format(package, destination)) == 0)
    end
    if executable:match("%.exe$") then
        local build = assert((dir .. BUILT):match("^(.+)/[^/]+$"))
        assert(
            os.execute(
                (
                    "for dll in '%s'/*.dll; do [ ! -f \"$dll\" ] || cp \"$dll\" '%s/' || exit 1; done"
                ):format(build, destination)
            ) == 0
        )
    end

    return "./" .. executable
end

-- One tree, one deliverable, and every claim about it. That a bundle runs under
-- an interpreter that has never heard of nupp, that it carries its resources,
-- that a second build of the same tree produces the same bytes, that it carries
-- what the build compiled rather than what is lying around the output directory,
-- that it says what it could not carry, and that it needs nothing from the tree
-- it came from are six claims about one project -- and were five cases and six
-- builds of the same three files.
--
-- The phases below run in the order they are written and each says what it
-- changed, because two of them do change the tree: the identity phase throws the
-- output directory away so the second build is cold, and the unreachable-resource
-- phase rewrites the manifest. Every assertion names the project it is about, so
-- a failure says which directory to open as well as which claim broke.
function M.oneBundleTreeCarriesRunsRebuildsAndTravelsAlone()
    local dir = tempProject({
        ["nupp.lua"] = MANIFEST,
        ["src/app/main.nupp"] = MAIN,
        ["src/app/greet.nupp"] = GREET,
        ["src/app/data/note.txt"] = "carried along\n",
        ["src/app/data/second.txt"] = "and another\n",
    })
    local where = " (built in " .. dir .. ")"

    local out, ok = run(dir, "'" .. NUPP .. "' build")
    assert(ok, "the binary target builds" .. where .. ": " .. out)
    local first = programBytes(dir)
    assert(first, "the program was written to build/app" .. where)
    -- Its sources are named relative to the project, so where the project sat
    -- is not part of the program, the core's bundle included.
    assert(
        not first:find(assert(dir:match("([^/]+)/*$")), 1, true),
        "the program does not name the directory it was built in" .. where
    )

    -- One file, runnable with no toolchain beside it.
    local ran, ranOk = run(dir, EXECUTABLE)
    assert(ranOk, "the program runs on its own" .. where .. ": " .. ran)
    assert(ran:find("hello, world", 1, true), "its modules came with it" .. where .. ": " .. ran)
    assert(ran:find("carried along", 1, true), "and its resources came with it" .. where .. ": " .. ran)

    -- Taken now, run in the last phase with this project deleted out from under it.
    local elsewhere = os.tmpname()
    os.remove(elsewhere)
    assert(os.execute("mkdir -p '" .. elsewhere .. "'") == 0)
    local relocated = copyProgram(dir, elsewhere)

    -- Byte-identical across builds. The packaging fixpoint rests on this, and a
    -- program that embedded a timestamp or a hash order would fail it in a way that
    -- reproduces once a week. The output directory goes first, so nothing is
    -- reused: the ordering has to be decided by the bundler rather than by
    -- whatever order the last build left behind.
    os.execute("rm -rf '" .. dir .. "/build'")
    local rebuilt, rebuiltOk = run(dir, "'" .. NUPP .. "' build")
    assert(rebuiltOk, "the discarded output directory builds again" .. where .. ": " .. rebuilt)
    assert(first == programBytes(dir), "two cold builds produce the same program" .. where)

    -- The output directory is also where native dependencies build, and their
    -- trees are full of .lua that is examples, tests and scripts, some of which is
    -- not a valid module -- so a program carries what the build compiled, not
    -- what it finds. This one arrives after the fact, the way a native build's does.
    assert(os.execute("mkdir -p '" .. dir .. "/build/native/examples'") == 0)
    local intruder = assert(io.open(dir .. "/build/native/examples/tool.lua", "wb"))
    intruder:write("#!/usr/bin/env lua\nprint(\"not a module\")\n")
    intruder:close()
    local beside, besideOk = run(dir, "'" .. NUPP .. "' build")
    assert(besideOk, "the build still succeeds beside a foreign tree" .. where .. ": " .. beside)
    local program = programBytes(dir)
    assert(not program:find("not a module", 1, true), "somebody else's script is not carried as a module" .. where)
    local again, againOk = run(dir, EXECUTABLE)
    assert(againOk, "and the program still runs" .. where .. ": " .. again)

    -- A resource staged beside the entry's directory rather than under it has no
    -- name a running program could ask for. It is left out and said out loud, so
    -- the manifest is rewritten here to ask for one that cannot be named, and the
    -- output directory goes again: this report is one a build makes from nothing
    -- rather than one an incremental build happened to keep.
    local reaching = MANIFEST:gsub('"src/app/data/%*%.txt"', '"src/app/data/*.txt", "extra/*.txt"')
    local rewritten = assert(io.open(dir .. "/nupp.lua", "wb"))
    rewritten:write(reaching)
    rewritten:close()
    assert(os.execute("mkdir -p '" .. dir .. "/extra'") == 0)
    local loose = assert(io.open(dir .. "/extra/loose.txt", "wb"))
    loose:write("not reachable\n")
    loose:close()
    os.execute("rm -rf '" .. dir .. "/build'")
    local reported, reportedOk = run(dir, "'" .. NUPP .. "' build")
    assert(reportedOk, "the build still succeeds with an unreachable resource" .. where .. ": " .. reported)
    assert(
        reported:find("could not be bundled", 1, true),
        "and says what it could not carry" .. where .. ": " .. reported
    )
    program = programBytes(dir)
    assert(
        not program:find("not reachable", 1, true),
        "the unreachable resource is not embedded under a name nothing reads" .. where
    )
    assert(program:find("carried along", 1, true), "the reachable one still is" .. where)

    -- Nothing beside it. A program that still needed its build tree would be one
    -- file in name only, and the failure would be somebody else's, later.
    os.execute("rm -rf '" .. dir .. "'")
    local alone, aloneOk = run(elsewhere, relocated)
    assert(aloneOk, "the copy runs with its whole project deleted (copied to " .. elsewhere .. "): " .. alone)
    assert(
        alone:find("hello, world", 1, true) and alone:find("carried along", 1, true),
        "modules and resources both survived the move (copied to " .. elsewhere .. "): " .. alone
    )
    os.execute("rm -rf '" .. elsewhere .. "'")
end

function M.aCoroutineOnlyTaskBundleDoesNotAcquireWorkersOrTime()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
   kind = "binary", stub = "nupp", entries = {"main"}, outDir = "build",
}}}}
]],
        [
            "src/main.nupp"
        ] = [[
const tasks = require("coroutine")
local answer = 0
do local scope = tasks.scope() ;
    answer = scope:spawn(function(): integer return 42 end):await()
end
print(answer)
]],
    })
    local out, ok = run(dir, "'" .. NUPP .. "' build")
    assert(ok, "the coroutine-only task program builds: " .. out)
    local ran, ranOk = run(dir, EXECUTABLE)
    assert(ranOk and ran == "42\n", "the standalone task program runs: " .. ran)
    os.execute("rm -rf '" .. dir .. "'")
end

local SNAPSHOT_PATH = "src/nupp/internal/snapshotapp.nupp"
local SNAPSHOT_PROGRAM = [[
module nupp.internal.snapshotapp
local snapshot = require("nupp.snapshot")

local input = io.open("closure.bin", "rb")
if input == nil then
    local function save(empty: integer?): string
        local count: integer = 40
        local graph: {[any]: any} = {}
        local function answer(): integer
            return 7
        end
        local function increment(): integer
            count = count + 1
            return count
        end
        local function read(): (integer, any, integer?)
            return count, graph, empty
        end
        graph.answer, graph.alias, graph[answer] = answer, answer, "key"
        graph.increment, graph.read = increment, read
        assert(not pcall(snapshot.durable, answer, {application = "closure", version = 1}))
        return snapshot.save(graph)
    end
    local file = assert(io.open("closure.bin", "wb"))
    file:write(save(nil))
    file:close()
    print("saved closure")
else
    local bytes = input:read("*a") as string
    input:close()
    local restored = snapshot.load(bytes)
    assert(restored.answer() == 7 and restored.answer == restored.alias)
    assert(restored[restored.answer] == "key")
    assert(restored.increment() == 41)
    local count, graph, empty = restored.read()
    assert(count == 41 and graph == restored and empty == nil)
    assert(not pcall(snapshot.loadData, bytes))
    local durable = snapshot.saveData({
        format = "nupp.snapshot.durable",
        formatVersion = 1,
        application = "closure",
        version = 1,
        root = bytes,
        sections = {closure = bytes}
    })
    assert(not pcall(snapshot.loadDurable, durable, {application = "closure"}))
    assert(not pcall(snapshot.section, durable, "closure", {application = "closure"}))
    print("restored closure")
end
]]

local function snapshotProject(program)
    return tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.snapshotapp"}, outDir = "build",
}}}}
]],
        [SNAPSHOT_PATH] = program or SNAPSHOT_PROGRAM
    })
end

function M.packagedSnapshotsRestoreClosureIdentityInAnotherProcess()
    local dir = snapshotProject()
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the closure snapshot binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "saved closure\n", "the first process saved a closure: " .. saved)
    local restored, restoredOk = run(dir, EXECUTABLE)
    assert(restoredOk and restored == "restored closure\n", "the next process restored it: " .. restored)
    os.execute("rm -rf '" .. dir .. "'")
end

local DURABLE_SNAPSHOT_PROGRAM = [[
module nupp.internal.snapshotapp
local snapshot = require("nupp.snapshot")

local entered = "__durable_snapshot_application_entered"
rawset(_G, entered, true)
local state = {count = 7}
local function select(copy: any): any
    assert(rawget(_G, entered) == nil)
    assert(copy == state)
    state.count = state.count + 5
    return copy
end
local function metadata(copy: any): any
    return {count = copy.count}
end
local function sections(copy: any): {[string]: any}
    return {earlier = {count = copy.count - 1}}
end
local bytes = snapshot.durable(state, {
    application = "durable", version = 1, path = "save.bin",
    select = select, metadata = metadata, sections = sections
})
assert(state.count == 7)
local header = snapshot.inspect(bytes)
assert(header.metadata.count == 12 and header.sections[1] == "earlier")
assert(snapshot.loadDurable(bytes, {application = "durable"}).count == 12)
assert(snapshot.section(bytes, "earlier", {application = "durable"}).count == 11)

local ok, problem = pcall(snapshot.durable, state, {
    application = "durable", version = 2, path = "save.bin",
    select = function(copy: any): any
        coroutine.yield()
        return copy
    end
})
assert(not ok and tostring(problem):find("a hook cannot suspend", 1, true))
local file = assert(io.open("save.bin", "rb"))
assert(file:read("*a") == bytes)
file:close()

local captures, restores = 0, 0
local resource = {name = "resource"}
snapshot.track(resource, "test.durable")
local resources: {snapshot.Resource} = {{
    kind = "test.durable",
    capture = function(object: any): string
        assert(object == resource)
        captures = captures + 1
        return object.name
    end,
    restore = function(placeholder: any, descriptor: string): nil
        restores = restores + 1
        placeholder.name = descriptor
    end
}}
local captured = snapshot.durable({first = resource, alias = resource}, {
    application = "durable", version = 1, resources = resources,
    select = function(copy: any): any
        assert(copy.first == copy.alias and next(copy.first) == nil)
        return copy
    end
})
assert(captures == 1 and restores == 0)
local result = snapshot.loadDurable(captured, {application = "durable", resources = resources})
assert(result.first == result.alias and result.first.name == "resource" and restores == 1)

print("isolated durable save")
]]

function M.packagedDurableSnapshotHooksRunOnAnIsolatedCopy()
    local dir = snapshotProject(DURABLE_SNAPSHOT_PROGRAM)
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the durable snapshot binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "isolated durable save\n", saved)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.packagedCheckpointResumesACoroutineInAnotherProcess()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
local snapshot = require("nupp.vm.snapshot")

local function exchange(start: integer): integer
    local more = coroutine.yield(start) as integer
    return start + more
end

local originalIdentity: thread? = nil
local function calculate(): integer
    local count = exchange(40)
    local current = coroutine.running()
    assert(current == originalIdentity)
    return count + 1
end

local function busy(): integer
    local sum: integer = 0
    for i = 1, 10000 do
        sum = sum + ((i % 17) as integer)
    end
    return sum
end

local function drive(thread: thread, expectedMain: thread?): integer
    local pauses = 0
    while true do
        local status = snapshot.stepThread(thread, 1000)
        if status[1] == 1 then
            assert(pauses > 1)
            if expectedMain ~= nil then
                assert(status[3] == expectedMain)
            end
            return status[2] as integer
        end
        assert(status[1] == 5 and coroutine.status(thread) == "suspended")
        pauses = pauses + 1
        assert(pauses < 500)
    end
end

local input = io.open("continuation.bin", "rb")
if input == nil then
    local original = coroutine.create(calculate)
    originalIdentity = original
    local ok, sent = coroutine.resume(original)
    assert(ok and sent == 40)
    assert(not pcall(snapshot.save, original))
    local bytes = snapshot.saveThread(original)
    local file = assert(io.open("continuation.bin", "wb"))
    file:write(bytes)
    file:close()
    local finished, result = coroutine.resume(original, 10)
    assert(finished and result == 51)
    local live = coroutine.create(busy)
    assert(not pcall(snapshot.stepThread, live, 0))
    assert(snapshot.stepThread(live, 24)[1] == 5)
    local planned = assert(io.open("paused.bin", "wb"))
    planned:write(snapshot.saveThread(live))
    planned:close()
    assert(drive(live) == 79978)
    local entered = false
    local main = coroutine.running() as thread
    assert(not pcall(snapshot.saveThread, main))
    local nested = coroutine.create(function(): (integer, thread)
        local child = coroutine.create(function(): integer
            entered = true
            return busy()
        end)
        local ok, result = coroutine.resume(child)
        assert(ok)
        return result as integer, main
    end)
    assert(snapshot.stepThread(nested, 64)[1] == 5 and entered)
    collectgarbage("collect")
    local nestedFile = assert(io.open("nested.bin", "wb"))
    nestedFile:write(snapshot.saveThread(nested))
    nestedFile:close()
    assert(drive(nested, main) == 79978)
    print("saved continuation")
else
    local bytes = input:read("*a") as string
    input:close()
    local copy = snapshot.loadThread(bytes)
    local finished, result = coroutine.resume(copy, 1)
    assert(finished and result == 42)
    assert(coroutine.status(copy) == "dead")
    local paused = assert(io.open("paused.bin", "rb"))
    local pausedBytes = paused:read("*a") as string
    paused:close()
    assert(drive(snapshot.loadThread(pausedBytes)) == 79978)
    local resumed, answer = coroutine.resume(snapshot.loadThread(pausedBytes))
    assert(resumed and answer == 79978)
    local nestedFile = assert(io.open("nested.bin", "rb"))
    local nestedBytes = nestedFile:read("*a") as string
    nestedFile:close()
    local nestedCopy = snapshot.loadThread(nestedBytes)
    collectgarbage("collect")
    local main = coroutine.running() as thread
    assert(drive(nestedCopy, main) == 79978)
    print("restored continuation")
end
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the continuation binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "saved continuation\n", saved)
    local restored, restoredOk = run(dir, EXECUTABLE)
    assert(restoredOk and restored == "restored continuation\n", restored)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.runDurableSnapshotHooksReplayLoadedCodeInTheScratchInstance()
    local dir = snapshotProject(DURABLE_SNAPSHOT_PROGRAM)
    local saved, ok = run(dir, "'" .. NUPP .. "' run " .. SNAPSHOT_PATH)
    assert(ok and saved == "isolated durable save\n", saved)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aFileCheckpointReopensWithoutTruncatingAndRefusesChangedContents()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
local snapshot = require("nupp.snapshot")
local files = require("nupp.vm.files")

local checkpoint = io.open("files.bin", "rb")
if checkpoint == nil then
    local writable = assert(files.open("writes.txt", "w+"))
    assert(files.fileWrite(writable, "original writer") == 15)
    assert(files.fileSeek(writable, 3, "set") == 3)
    local plain = assert(io.open("verified.txt", "wb"))
    plain:write("abcdef")
    plain:close()
    local readable = assert(files.open("verified.txt", "r"))
    assert(files.fileRead(readable, 3) == "abc")
    local ok, why = pcall(files.checkpointFiles)
    assert(not ok and tostring(why):find("refuse strategy", 1, true))
    snapshot.fileStrategy("writes.txt", "reopen")
    snapshot.fileStrategy("future.txt", "verify")
    local state = files.checkpointFiles()
    local data = assert(io.open("files.bin", "wb"))
    data:write(snapshot.saveData(state))
    data:close()
    files.fileClose(readable)
    files.fileClose(writable)
    local later = assert(files.open("verified.txt", "r"))
    assert(later > readable)
    files.fileClose(later)
    print("captured native files")
else
    local bytes = checkpoint:read("*a") as string
    checkpoint:close()
    local state = snapshot.loadData(bytes)
    local ok, why = pcall(files.restoreFiles, state)
    if not ok then
        assert(tostring(why):find("contents changed since the capture", 1, true))
        assert(files.filePosition(1) == nil)
        local opened = assert(files.open("writes.txt", "r"))
        assert(opened == 1 and files.fileRead(opened, 15) == "original writer")
        files.fileClose(opened)
        print("refused changed file")
    else
        assert(files.filePosition(1) == 3 and files.fileSize(1) == 15)
        assert(files.fileRead(1, 12) == "ginal writer")
        assert(files.fileRead(2, 3) == "def")
        local recaptured = files.checkpointFiles()
        local number = 0
        for _ in pairs(recaptured.rules) do
            number = number + 1
        end
        assert(number == 2 and recaptured.nextHandle == state.nextHandle)
        files.fileClose(1)
        files.fileClose(2)
        print("restored native files")
    end
end
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the file checkpoint binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "captured native files\n", saved)
    local restored, restoredOk = run(dir, EXECUTABLE)
    assert(restoredOk and restored == "restored native files\n", restored)
    local changed = assert(io.open(dir .. "/verified.txt", "wb"))
    changed:write("uvwxzy")
    changed:close()
    local refused, refusedOk = run(dir, EXECUTABLE)
    assert(refusedOk and refused == "refused changed file\n", refused)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.supervisedCoreReplacesAndForksAProgressingGame()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
local vm = require("nupp.vm")
local snapshot = require("nupp.snapshot")
local clock = require("nupp.vm.clock")

local function counter(start: integer): integer
    local total = start
    for n = 1, 12000 do
        total = total + n % 11
    end
    return total
end

local function finish(turn: function(): (string?, string?)): integer
    for _ = 1, 2000 do
        local status, payload = turn()
        if status == "done" then
            return snapshot.loadData(payload as string) as integer
        end
        assert(status == nil or status == "active", status)
        if status == nil then
            clock.sleep(1)
        end
    end
    error("the game did not finish")
end

do
    local game = vm.spawn(counter, 40)
    local original = game:generation()
    game:step(original, 0)
    game:step(original, 0)
    local checkpoint = game:capture()
    assert(game:poll(original) == "active")
    assert(game:poll(original) == nil)
    do
        local fork = game:fork(checkpoint)
        local forkToken = fork:generation()
        assert(forkToken ~= original)
        assert(finish(function(): (string?, string?)
            fork:step(forkToken, 0)
            return fork:poll(forkToken)
        end) == 60045)
    end
    assert(not pcall(function(): nil
        local _candidate = game:prepareRestore("invalid checkpoint")
    end))
    assert(game:generation() == original)
    do
        local _candidate = game:prepareRestore(checkpoint)
        assert(not pcall(function(): nil
            game:step(original, 0)
        end))
    end
    assert(finish(function(): (string?, string?)
        game:step(original, 0)
        return game:poll(original)
    end) == 60045)
    local replacement = game:prepareRestore(checkpoint)
    local current, retirement = game:replace(replacement)
    assert(current ~= original and retirement == nil)
    -- The host holds the game by its handle and a generation, never by an object
    -- inside it, so publishing the restore leaves the retired generation unusable.
    assert(not pcall(function(): nil
        game:poll(original)
    end))
    assert(not pcall(function(): nil
        game:step(original, 0)
    end))
    assert(finish(function(): (string?, string?)
        game:step(current, 0)
        return game:poll(current)
    end) == 60045)
end
print("supervised core checkpoint")
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the supervised core binary builds: " .. built)
    local output, ran = run(dir, EXECUTABLE)
    assert(ran and output == "supervised core checkpoint\n", output)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.supervisedCoreReopensAFileWhenReplacingItsGame()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
local vm = require("nupp.vm")
local snapshot = require("nupp.snapshot")
local clock = require("nupp.vm.clock")

local function openAsset(path: string): (integer, string)
    local files = require("nupp.vm.files")
    local file = assert(files.open(path, "r"))

    local first = assert(files.fileRead(file, 4))

    return file, first
end

local function reader(path: string): string
    local file, first = openAsset(path)
    local n: integer = 0
    for i = 1, 16000 do
        n = n + ((i % 5) as integer)
    end
    assert(n == 32000)
    local files = require("nupp.vm.files")
    local rest = assert(files.fileRead(file, 4))
    files.fileClose(file)

    return first .. rest
end

local function write(text: string): nil
    local file = assert(io.open("asset.txt", "wb"))
    file:write(text)
    file:close()
end

local function awaitSlice(borrows game: any, generation: string): (string, string?)
    game:step(generation, 0)
    for _ = 1, 2000 do
        local status, payload = game:poll(generation)
        if status ~= nil then
            return status, payload
        end
        clock.sleep(1)
    end
    error("the reader did not finish its slice")
end

local function finish(borrows game: any, generation: string): string
    for _ = 1, 200 do
        local status, payload = awaitSlice(game, generation)
        if status == "done" then
            return snapshot.loadData(payload as string) as string
        end
        assert(status == "active", payload and tostring(snapshot.loadData(payload)) or status)
    end
    error("the reader did not finish")
end

write("abcdefgh")
do
    local game = vm.spawn(reader, "asset.txt")
    local original = game:generation()
    for _ = 1, 6 do
        local status, payload = awaitSlice(game, original)
        assert(status == "active", payload and tostring(snapshot.loadData(payload)) or status)
    end
    local checkpoint = game:capture()
    assert(finish(game, original) == "abcdefgh")
    local candidate = game:prepareRestore(checkpoint)
    local current, retirement = game:replace(candidate)
    assert(current ~= original and retirement == nil)
    assert(finish(game, current) == "abcdefgh")
    write("abcdWXYZ")
    local accepted, problem = pcall(function(): nil
        local _candidate = game:prepareRestore(checkpoint)
    end)
    assert(not accepted and tostring(problem):find("contents changed", 1, true), tostring(problem))
    assert(game:generation() == current)
end
print("supervised file checkpoint")
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the supervised file binary builds: " .. built)
    local output, ran = run(dir, EXECUTABLE)
    assert(ran and output == "supervised file checkpoint\n", output)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.packagedCheckpointDistinguishesSameNamedRecords()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
const snapshots = require("nupp.vm.snapshot")
const first = require("nupp.internal.recordsone")
const second = require("nupp.internal.recordstwo")

local function body(left: first.Source, right: second.Source): string
    coroutine.yield()

    return left:label() .. right:label()
end

local input = io.open("records.bin", "rb")
if input == nil then
    local thread = coroutine.create(body, first.Source(name = "one"), second.Source(count = 2))
    assert(coroutine.resume(thread))
    local output = assert(io.open("records.bin", "wb"))
    output:write(snapshots.saveThread(thread))
    output:close()
    print("saved two record declarations")
else
    local bytes = input:read("*a") as string
    input:close()
    local thread = snapshots.loadThread(bytes)
    local ok, label = coroutine.resume(thread)
    assert(ok and label == "one2", label)
    print("restored two record declarations")
end
]]
    )
    local first = assert(io.open(dir .. "/src/nupp/internal/recordsone.nupp", "wb"))
    first:write(
        [[
module nupp.internal.recordsone
export record Source
    name: string

    function label(self): string
        return self.name
    end
end
]]
    )
    first:close()
    local second = assert(io.open(dir .. "/src/nupp/internal/recordstwo.nupp", "wb"))
    second:write(
        [[
module nupp.internal.recordstwo
export record Source
    count: integer

    function label(self): string
        return tostring(self.count)
    end
end
]]
    )
    second:close()
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the checkpoint binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "saved two record declarations\n", saved)
    local restored, restoredOk = run(dir, EXECUTABLE)
    assert(restoredOk and restored == "restored two record declarations\n", restored)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.supervisedCoreRestoresABufferedLuaFile()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
local vm = require("nupp.vm")
local snapshot = require("nupp.snapshot")
local clock = require("nupp.vm.clock")

local function reader(path: string): string
    local file = assert(io.open(path, "rb"))
    local first = assert(file:read(4))
    assert(file:seek() == 4)
    local n: integer = 0
    for i = 1, 16000 do
        n = n + ((i % 5) as integer)
    end
    assert(n == 32000 and file:seek() == 4)
    local rest = assert(file:read(4))
    file:close()

    return first .. rest
end

local function write(text: string): nil
    local file = assert(io.open("asset.txt", "wb"))
    file:write(text)
    file:close()
end

local function awaitSlice(borrows game: any, generation: string): (string, string?)
    game:step(generation, 0)
    for _ = 1, 2000 do
        local status, payload = game:poll(generation)
        if status ~= nil then
            return status, payload
        end
        clock.sleep(1)
    end
    error("the reader did not finish its slice")
end

local function finish(borrows game: any, generation: string): string
    for _ = 1, 200 do
        local status, payload = awaitSlice(game, generation)
        if status == "done" then
            return snapshot.loadData(payload as string) as string
        end
        assert(status == "active", payload and tostring(snapshot.loadData(payload)) or status)
    end
    error("the reader did not finish")
end

write("abcdefgh")
do
    local game = vm.spawn(reader, "asset.txt")
    local original = game:generation()
    for _ = 1, 6 do
        local status, payload = awaitSlice(game, original)
        assert(status == "active", payload and tostring(snapshot.loadData(payload)) or status)
    end
    local checkpoint = game:capture()
    assert(finish(game, original) == "abcdefgh")
    local candidate = game:prepareRestore(checkpoint)
    local current, retirement = game:replace(candidate)
    assert(current ~= original and retirement == nil)
    assert(finish(game, current) == "abcdefgh")
    write("abcdWXYZ")
    local accepted, problem = pcall(function(): nil
        local _candidate = game:prepareRestore(checkpoint)
    end)
    assert(not accepted and tostring(problem):find("contents changed", 1, true), tostring(problem))
    assert(game:generation() == current)
end
print("supervised buffered file checkpoint")
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the supervised buffered file binary builds: " .. built)
    local output, ran = run(dir, EXECUTABLE)
    assert(ran and output == "supervised buffered file checkpoint\n", output)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.supervisedCoreRestoresTheClockAndPendingTimer()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
const vm = require("nupp.vm")
const data = require("nupp.snapshot")
const clock = require("nupp.vm.clock")

local function sleeper(): number
    local nested = coroutine.create(function(): number
        const start = clock.now()
        assert(start == 10)
        coroutine.sleep(25)
        return clock.now() - start
    end)
    local ok, result = coroutine.resume(nested)
    assert(ok, result)

    return result as number
end

local function awaitSlice(borrows game: any, generation: string, now: number): (string, string?)
    game:step(generation, now)
    for _ = 1, 2000 do
        local status, payload = game:poll(generation)
        if status ~= nil then
            return status, payload
        end
        clock.sleep(1)
    end
    error("the clock test did not finish its slice")
end

local function finish(borrows game: any, generation: string): number
    for _ = 1, 20 do
        local status, payload = awaitSlice(game, generation, 35)
        if status == "done" then
            return data.loadData(payload as string) as number
        end
        assert(status == "active", payload and tostring(data.loadData(payload)) or status)
    end
    error("the game did not wake")
end

do
    local game = vm.spawn(sleeper)
    local original = game:generation()
    for _ = 1, 20 do
        local status, payload = awaitSlice(game, original, 10)
        assert(status == "active", payload and tostring(data.loadData(payload)) or status)
    end
    assert(awaitSlice(game, original, 34) == "active")
    local checkpoint = game:capture()
    assert(not pcall(function(): nil
        game:step(original, 33)
    end))
    assert(not pcall(function(): nil
        game:step(original, 34.5)
    end))
    local prepared = game:prepareRestore(checkpoint)
    local restored, retirement = game:replace(prepared)
    assert(restored ~= original and retirement == nil)
    assert(not pcall(function(): nil
        game:step(restored, 33)
    end))
    assert(awaitSlice(game, restored, 34) == "active")
    assert(finish(game, restored) == 25)
end

print("supervised clock checkpoint")
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the supervised clock binary builds: " .. built)
    local output, ran = run(dir, EXECUTABLE)
    assert(ran and output == "supervised clock checkpoint\n", output)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.supervisedCoreRefusesAnOpenSocket()
    local dir = snapshotProject(
        [[
module nupp.internal.snapshotapp
const vm = require("nupp.vm")
const data = require("nupp.snapshot")
const net = require("nupp.vm.net")
const clock = require("nupp.vm.clock")

local function server(): integer
    local listener = assert(net.listen("127.0.0.1", 0, 4, false))
    local total: integer = 0
    for i = 1, 16000 do
        total = total + ((i % 5) as integer)
    end
    net.closeListener(listener)

    return total
end

local function awaitSlice(borrows game: any, generation: string): (string, string?)
    game:step(generation, 0)
    for _ = 1, 2000 do
        local status, payload = game:poll(generation)
        if status ~= nil then
            return status, payload
        end
        clock.sleep(1)
    end
    error("the socket test did not finish its slice")
end

do
    local game = vm.spawn(server)
    local generation = game:generation()
    for _ = 1, 6 do
        local status, payload = awaitSlice(game, generation)
        assert(status == "active", payload and tostring(data.loadData(payload)) or status)
    end
    local saved, problem = pcall(function(): string
        return game:capture()
    end)
    assert(not saved and tostring(problem):find("1 live socket endpoints", 1, true), tostring(problem))
    assert(game:generation() == generation)
    local result: integer? = nil
    for _ = 1, 200 do
        local status, payload = awaitSlice(game, generation)
        if status == "done" then
            result = data.loadData(payload as string) as integer
            break
        end
        assert(status == "active", payload and tostring(data.loadData(payload)) or status)
    end
    assert(result == 32000)
    assert(#game:capture() > 0)
end
print("live socket refused")
]]
    )
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the supervised socket binary builds: " .. built)
    local output, ran = run(dir, EXECUTABLE)
    assert(ran and output == "live socket refused\n", output)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.runSnapshotsRestoreLoadedClosuresOnlyWithTheSameCode()
    local dir = snapshotProject()
    local command = "'" .. NUPP .. "' run " .. SNAPSHOT_PATH
    local saved, savedOk = run(dir, command)
    assert(savedOk and saved == "saved closure\n", "the first run saved a loaded closure: " .. saved)
    local restored, restoredOk = run(dir, command)
    assert(restoredOk and restored == "restored closure\n", "the next run restored it: " .. restored)

    local source = assert(io.open(dir .. "/" .. SNAPSHOT_PATH, "wb"))
    source:write((SNAPSHOT_PROGRAM:gsub("return 7", "return 8")))
    source:close()
    local changed, changedOk = run(dir, command)
    assert(not changedOk and changed:find("snapshot: function/compiler digest changed", 1, true), changed)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aBundleCarriesTheRockModulesItWasToldTo()
    local dir = tempProject({
        ["nupp.lua"] = ROCK_MANIFEST,
        ["src/app/main.nupp"] = ROCK_MAIN,
        ["vendor/tinyrock/tinyrock.lua"] = "return {answer = 42}\n",
        ["vendor/tinyrock/tinyrock-1.0-1.rockspec"] = TINY_ROCKSPEC,
    })
    local out, ok = run(dir, "'" .. NUPP .. "' build")
    assert(ok, "the binary target builds: " .. out)
    test.eq(
        readFile(dir .. "/.rocks/share/lua/5.1/tinyrock.lua"),
        "return {answer = 42}\n",
        "LuaRocks installs the vendored module in the fresh project tree"
    )

    -- With an empty search path, so nothing installed on this machine can
    -- answer the require: what runs is what the program brought.
    local ran, ranOk = run(dir, "LUA_PATH= LUA_CPATH= " .. EXECUTABLE)
    assert(ranOk, "the program runs with nothing on its path: " .. ran)
    assert(ran:find("answer 42", 1, true), "the rock's module came with it: " .. ran)
    os.execute("rm -rf '" .. dir .. "'")
end

function M.theStandardLibrarySurfaceIsTypedAndOwnedOutsideThisTree()
    local dir = tempProject({
        ["nupp.lua"] = STD_MANIFEST,
        ["input.txt"] = "hello\n",
        -- The library is typed, not `any`.
        ["typed.nupp"] = [[
local wrong: integer = io.open("x", "r")

return wrong
]],
        -- `types`' checked functions travel with it.
        [
            "format.nupp"
        ] = [[
local function format<F is string>(
    value: F,
    ...: unpackof types.formatarguments(F)
): string
    return string.format(value, ...)
end

print(format("%s=%d", "answer", 42))
]],
        -- Typed is not enough on its own: the ownership contract has to cross too,
        -- or an ordinary local cannot arrange automatic cleanup.
        ["acquire.nupp"] = [[
do
    local file = assert(io.open("input.txt", "r"))
    print(file:read("*a"))
end
]],
        ["leak.nupp"] = [[
local handle = assert(io.open("input.txt", "r"))

return 1
]],
        -- And the workers surface carries both halves.
        ["workerstyped.nupp"] = [[
local tasks = require("coroutine")
local wrong: integer = tasks.scope
return wrong
]],
        [
            "workersowned.nupp"
        ] = [[
local tasks = require("coroutine")
do local scope = tasks.scope() ;
    print(scope ~= nil)
end
return true
]],
    })
    local where = " (checked in " .. dir .. ")"
    local report = run(dir, "'" .. NUPP .. "' check")

    assert(diagnosed(report, "typed.nupp", "NUPP2001"), "the std surface is typed, not any" .. where .. ": " .. report)
    assert(
        not report:find("format.nupp", 1, true),
        "types checked functions are carried with the compiler" .. where .. ": " .. report
    )
    assert(
        diagnosed(report, "workerstyped.nupp", "NUPP2001"),
        "the workers surface is typed rather than gradual" .. where .. ": " .. report
    )
    -- An untouched ordinary owner is discharged by its lexical scope rather than
    -- diagnosed as forgotten, and a worker scope carries the same obligation.
    assert(
        not diagnosed(report, "leak.nupp", "NUPP2603"),
        "the ordinary owner receives automatic cleanup" .. where .. ": " .. report
    )
    assert(
        not diagnosed(report, "workersowned.nupp", "NUPP2603"),
        "a worker scope carries its automatic drain obligation" .. where .. ": " .. report
    )
    -- And each of the two checks clean rather than merely escaping that one code,
    -- which is what their own `check` exiting zero used to say before the files
    -- were checked together with the ones that are meant to fail.
    assert(
        not report:find("leak.nupp", 1, true),
        "an ordinary owner is diagnosed for nothing at all" .. where .. ": " .. report
    )
    assert(
        not report:find("workersowned.nupp", 1, true),
        "an owned worker scope is diagnosed for nothing at all" .. where .. ": " .. report
    )

    -- The private cleanup has to link and run, not only check.
    local acquired, acquiredOk = run(dir, "'" .. NUPP .. "' run acquire.nupp")
    assert(
        acquiredOk and acquired == "hello\n\n",
        "the standard-library private cleanup links and runs" .. where .. ": " .. acquired
    )
    os.execute("rm -rf '" .. dir .. "'")
end

function M.aBinaryNamesTheNuppRuntimeAsItsStub()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {
   include = {"src"},
   build = {default = "app", targets = {app = {
      kind = "binary", entries = {"main"}, stub = "third-party-host",
   }}},
}
]],
        ["src/main.nupp"] = "return 42\n",
    })
    local out, ok = run(dir, "'" .. NUPP .. "' build")
    os.execute("rm -rf '" .. dir .. "'")
    assert(not ok and out:find('stub must be "nupp"', 1, true), "a foreign stub is refused: " .. out)
end

return M
