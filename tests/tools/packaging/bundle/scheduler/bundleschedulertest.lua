local fixture = require("helpers.bundlefixture")
local NUPP = fixture.NUPP
local tempProject = fixture.tempProject
local readFile = fixture.readFile
local run = fixture.run
local stampRustHost = fixture.stampRustHost

local test = require("helpers.bundlefixture").test
local EXECUTABLE = require("helpers.bundlefixture").EXECUTABLE
local BUILT = require("helpers.bundlefixture").BUILT

local M = {}

function M.aStampedBinaryRunsStructuredTasksOnTheSharedScheduler()
    local dir = tempProject({
        ["shared-bytes.bin"] = "engine\0bytes\255",
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
   kind = "binary", stub = "nupp", entries = {"nupp.internal.workerapp"}, outDir = "build",
}}}}
]],
        [
            "src/counter/provider.nupp"
        ] = [[module counter.provider
local count: integer = 0
export function next(): integer
    count = count + 1
    return count
end]],
        [
            "src/counter/init.nupp"
        ] = [[module counter
const implementation = require("counter.provider")
export const next = implementation.next]],
        [
            "src/jobs.nupp"
        ] = [[
module jobs
local counter = require("counter")
export function nextCounter(): integer
    return counter.next()
end

export function square(value: integer): integer
    return value * value
end

export function pair(value: integer): (integer, string)
    return value * 2, "done"
end

local function failInsideWorker(): nil
    error("deliberate worker failure", 0)
end

export function fail(): nil
    failInsideWorker()
end

export record Box
    value: integer

    record Label
        text: string

        function size(self): integer
            return #self.text
        end
    end

    function doubled(self): integer
        return self.value * 2
    end
end

export function doubleBox(box: Box): integer
    return box:doubled()
end

export function bumpBox(box: Box): Box
    box.value = box.value + 1
    return box
end

export function labelSize(label: Box.Label): integer
    return label:size()
end

export function gradual(value: any): integer
    return 1
end

export function echo(value: string): string
    return value
end

export record Payload
    id: integer
    label: string
    ready: boolean
end

export function echoPayload(value: Payload): Payload
    return value
end

export function echoDynamic(value: any): any
    return value
end

export function attachmentMarkers(value: any): string
    return value.region:tostring()
        .. ":" .. tostring(value.markers.region.__nuppRegion)
        .. ":" .. tostring(value.markers.moved.__nuppMoved)
        .. ":" .. tostring(value.markers.escaped.__nuppAttachmentTable.nested)
end

export record Sparse
    id: integer
    ready: boolean
    note: string?
end

export function echoSparse(value: Sparse): Sparse
    return value
end

const sharedbytes = bytes.SharedBytes

export function firstByte(region: bytes.SharedBytes): integer
    return region:view(0, 1)[1]
end

const heap = table.Array

export function stamp(takes frame: affine(table.Array<uint8>, table.Array.destroy), value: integer): affine(table.Array<uint8>, heap.destroy)
    local writable = frame:write()
    writable[1] = value % 256
    own.drop(writable)

    return frame
end

export function total(takes values: affine(table.Array<int32>, table.Array.destroy)): integer
    local sum: integer = 0
    do
        local readable = values:read()
        for index = 1, #readable do
            sum = sum + readable[index]
        end
    end
    own.drop(values)

    return sum
end

const tasks = require("coroutine")

export function untilCancelled(): nil
    while true do tasks.checkpoint() end
end

export function nested(shards: integer): integer
    local squared: integer = 0
    do local scope = tasks.scope() ;
        squared = scope:work(|| -> shards * shards):await()
    end

    return squared
end
]],
        [
            "src/nupp/internal/progressjobs.nupp"
        ] = [[
module nupp.internal.progressjobs

const {type Sender, type Receiver} = require("nupp.workers.internal.channeltypes")

export function collect(takes incoming: Receiver<boolean>, takes outgoing: Sender<boolean>): integer
    local commands = incoming
    local ready = outgoing
    @nosuspend do
        coroutine.report(phase = "collecting", completed = 0, total = 2, unit = "items")
    end
    ready:send(true)
    const kind, go = commands:receive()
    assert(kind == "value" and go)
    coroutine.checkpoint(completed = 1)
    coroutine.report(completed = 2)
    return 2
end

export function fail(): nil
    coroutine.report(phase = "checking", completed = 1, total = 3)
    error("progress worker failed", 0)
end
]],
        [
            "src/nupp/internal/workerapp.nupp"
        ] = [[
module nupp.internal.workerapp

const capture = require("capture")
const jobs = require("jobs")
const progressJobs = require("nupp.internal.progressjobs")
const tasks = require("coroutine")
const sharedbytes = bytes.SharedBytes

do
    local scope = tasks.scope()
    const reporter = scope:spawn(|| -> do
        @nosuspend do
            tasks.report(phase = "reading", completed = 2, total = 4)
        end
        return "ready"
    end)
    assert(reporter:await() == "ready")
    const report = reporter:inspect().report
    assert(report ~= nil and report.percentage == 50)
end

-- The first report crosses the worker boundary before its result exists.
-- Later updates are coalesced at this cadence and the final value is flushed.
do
    local scope = tasks.scope(observationms = 3600000)
    local go, incoming = scope:channel<boolean>(1, 64)
    local signal, ready = scope:channel<boolean>(1, 64)
    const worker = scope:work(incoming, signal, progressJobs.collect)
    const kind, started = ready:receive()
    assert(kind == "value" and started)
    const startedTask = worker:inspect()
    const early = startedTask.report
    assert(early ~= nil and early.phase == "collecting" and early.completed == 0)
    assert(early.total == 2 and early.unit == "items" and early.percentage == 0)
    go:send(true)
    assert(worker:await() == 2)
    const latest = worker:inspect()
    assert(latest.status == "done" and latest.id == startedTask.id)
    const completed = latest.report
    assert(completed ~= nil and completed.completed == 2 and completed.percentage == 100)
    assert(early.completed == 0)
end

-- A failure releases the bridge worker even if nobody observed its report
-- while it ran. The existing task handle still owns its final snapshot.
do
    const ok, problem = pcall(function(): nil
        local scope = tasks.scope()
        const failed = scope:work(progressJobs.fail)
        const completed = pcall(function(): nil
            failed:await()
        end)
        assert(not completed)
        const latest = failed:inspect()
        const report = latest.report
        assert(latest.status == "failed" and report ~= nil and report.completed == 1)
    end)
    assert(not ok and tostring(problem):find("progress worker failed", 1, true) ~= nil)
end

-- A dedicated worker answers, fails, and starts while pooled children hold
-- threads. The VM gives each worker a thread of its own, up to 64, so the
-- pooled children here leave the dedicated one at least the last of them.
for _ = 1, 3 do
    do local scope = tasks.scope() ;
        local value, label = scope:worker(9, jobs.pair):await()
        assert(value == 18 and label == "done")
    end
end

do
    local lanes = math.max(1, math.min(os.info().parallelism, 63)) as integer
    local ok, problem = pcall(function(): nil
        do local scope = tasks.scope(inspect = true) ;
            for _ = 1, lanes do
                scope:work(jobs.untilCancelled)
            end
            const dedicated = scope:worker(7, jobs.square)
            const observed = dedicated:inspect()
            const family = scope:inspect()
            assert(observed.scope == family.id)
            assert(#family.active >= lanes)
            local squared = dedicated:await()
            const finished = dedicated:inspect()
            assert(finished.id == observed.id and finished.status == "done")
            assert(finished.scope == family.id)
            for _, child in ipairs(scope:inspect().active) do
                assert(child.id ~= finished.id, "a completed worker stayed in the active scope")
            end
            scope:cancel()
            assert(squared == 49)
        end
    end)
    assert(ok, tostring(problem))
end

do
    local ok, problem = pcall(function(): nil
        do local scope = tasks.scope() ;
            scope:worker(jobs.fail):await()
        end
    end)
    assert(not ok and tostring(problem):find("deliberate worker failure", 1, true) ~= nil)
end

local counter = require("counter")
for index = 1, 100 do assert(counter.next() == index) end
do local scope = tasks.scope() ;
    local independent = scope:work(jobs.nextCounter)
    -- A LuaJIT worker is a fresh Lua state that runs its modules again, so its
    -- provider starts over; a VM worker runs none of its modules' bodies and
    -- receives the provider state its function reaches as a copy.
    const fresh = rawget(_G, "__nupp_load_image") == nil and 1 or 101
    assert(independent:await() == fresh, "the worker has its own provider state")
    assert(counter.next() == 101, "worker initialization does not mutate the caller's provider")
    const left = scope:work(6, jobs.square)
    const right = scope:work(7, jobs.square)
    const paired = scope:work(5, jobs.pair)
    const box = jobs.Box(value = 8)
    local dynamicBox = box as any
    dynamicBox.extra = "kept"
    const boxed = scope:work(box, jobs.doubleBox)
    const returnedBox = scope:work(box, jobs.bumpBox)
    const gradualBox = scope:work(box, jobs.gradual)
    const nested = scope:work(jobs.Box.Label(text = "worker"), jobs.labelSize)
    const text = scope:work("native string", jobs.echo)
    const payload = scope:work(jobs.Payload(id = 9, label = "schema", ready = true), jobs.echoPayload)
    local malformed = jobs.Payload(id = 10, label = "fallback", ready = false)
    local dynamicMalformed = malformed as any
    const wrote, problem = pcall(function(): nil
        dynamicMalformed.id = "dynamic"
    end)
    assert(not wrote, "a dynamic write still preserves the declared record field")
    assert(tostring(problem):find("value does not match the declared type of field id of Payload", 1, true) ~= nil, tostring(problem))
    assert(malformed.id == 10, "a refused write leaves the record unchanged")
    const checkedPayload = scope:work(malformed, jobs.echoPayload)
    const anyPayload = scope:work(jobs.Payload(id = 11, label = "any", ready = false), jobs.echoDynamic)
    local spare = jobs.Payload(id = 12, label = "extra", ready = true)
    local dynamicSpare = spare as any
    dynamicSpare.extra = "spare"
    const extraPayload = scope:work(spare, jobs.echoPayload)
    const region = sharedbytes.copy("region payload")
    const regionByte = scope:work(region:slice(7, 7), jobs.firstByte)
    const markerResult = scope:work({
        region = region:slice(0, 6),
        markers = {
            region = {__nuppRegion = 17},
            moved = {__nuppMoved = 99},
            escaped = {__nuppAttachmentTable = {nested = true}},
        },
    }, jobs.attachmentMarkers)
    const sparse = scope:work(jobs.Sparse(id = 13, ready = true), jobs.echoSparse)
    const noted = scope:work(jobs.Sparse(id = 14, ready = false, note = "held"), jobs.echoSparse)
    local doubled, label = paired:await()
    const leftValue = left:await()
    const restored = returnedBox:await()
    const restoredPayload = payload:await()
    const restoredChecked = checkedPayload:await()
    const restoredAny = anyPayload:await()
    const restoredExtra = extraPayload:await()
    const restoredSparse = sparse:await()
    const restoredNoted = noted:await()
    print(
        leftValue,
        left:await(),
        right:await(),
        doubled,
        label,
        boxed:await(),
        restored:doubled(),
        restored is jobs.Box,
        (restored as any).extra,
        gradualBox:await(),
        nested:await(),
        text:await(),
        restoredPayload.id,
        restoredPayload.label,
        restoredPayload.ready,
        restoredPayload is jobs.Payload,
        (restoredChecked as any).id,
        restoredChecked is jobs.Payload,
        (restoredAny as any).id,
        restoredAny is jobs.Payload,
        (restoredExtra as any).extra,
        restoredExtra is jobs.Payload,
        restoredSparse.id,
        restoredSparse.note == nil,
        restoredSparse is jobs.Sparse,
        restoredNoted.note,
        regionByte:await(),
        markerResult:await(),
        region:slice(0, 6):tostring()
    )
end
print(capture.run(40))

local nestedOk, nestedProblem = pcall(function(): nil
    do local scope = tasks.scope() ;
        scope:work(4, jobs.nested):await()
    end
end)
print(not nestedOk, tostring(nestedProblem):find("another worker scope", 1, true) ~= nil)


local ok, problem = pcall(function(): nil
    do local scope = tasks.scope() ;
        scope:work(jobs.fail)
    end
end)
print(ok, tostring(problem):find("deliberate worker failure", 1, true) ~= nil)
assert(tostring(problem):find("stack traceback:", 1, true) ~= nil, tostring(problem))
assert(tostring(problem):find("nupp-worker", 1, true) ~= nil, tostring(problem))
if io.cli.args[1] == "check-stack" then
    assert(tostring(problem):find("failInsideWorker", 1, true) ~= nil, tostring(problem))
end

local copied, copyProblem = pcall(function(): nil
    do local scope = tasks.scope() ;
        scope:work(setmetatable({value = 1}, {}), jobs.gradual)
    end
end)
print(copied, tostring(copyProblem):find("has a metatable", 1, true) ~= nil)

const heap = table.Array

local frame = heap.alloc(ffi.typeof<uint8>(), 64)
do local scope = tasks.scope() ;
    frame = scope:work(frame, 200, jobs.stamp):await()
end
do
    local readable = frame:read()
    print(frame.count, readable[1])
end
own.drop(frame)

local counts = heap.alloc(ffi.typeof<int32>(), 5)
do
    local writable = counts:write()
    for index = 1, 5 do
        writable[index] = index * 3
    end
    own.drop(writable)
end
do local scope = tasks.scope() ;
    print(scope:work(counts, jobs.total):await())
end

local dynamicShared = sharedbytes as any
assert(dynamicShared.Builder == nil and dynamicShared.newBuilder == nil and dynamicShared.readFile == nil)
assert(dynamicShared.__regionParts == nil and dynamicShared.__regionFromParts == nil)
local loaded, readProblem = sharedbytes.readfile("shared-bytes.bin")
if loaded == nil then error(readProblem or "shared byte file failed") end
assert(loaded:len() == 13 and loaded:tostring() == "engine\0bytes\255")
local absent, missingReason = sharedbytes.readfile("missing-shared-bytes.bin")
assert(absent == nil and type(missingReason) == "string")

local builder = bytes.Buffer.create()
local lease = builder:reserve(3)
do local writer = lease:span() ;
    writer[1] = 104
    writer[2] = 105
    writer[3] = 33
end
lease:commit(2)
builder:put("!")
print(builder:freeze():tostring())
]],
        [
            "src/capture.nupp"
        ] = [[
module capture

const jobs = require("jobs")
const tasks = require("coroutine")

export function run(base: integer): integer
    const box = jobs.Box(value = 21)
    do local scope = tasks.scope() ;
        const scalar = scope:work(2, |value: integer| -> base + value)
        const record = scope:work(|| -> box:doubled())
        return scalar:await() + record:await()
    end
end
]],
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the native worker binary builds: " .. built)
    local output, ranOk = run(dir, EXECUTABLE)
    assert(ranOk, "the native worker binary runs: " .. output)
    local checkedId = "10"
    local expected = "36\t36\t49\t10\tdone\t16\t18\ttrue\tkept\t1\t6\tnative string\t9\tschema\ttrue\ttrue\t"
        .. checkedId
        .. "\ttrue\t11\ttrue\tspare\ttrue\t13\ttrue\ttrue\theld\t112\tregion:17:99:true\tregion\n84\ntrue\ttrue\nfalse\ttrue\nfalse\ttrue\n64\t200\n45\nhi!\n"
    assert(output == expected, "results, records, captures, and failures cross structured cleanup: " .. output)
    require("helpers.scratchdir").remove(dir)
end

-- A game stepped as the supervised core steps one, with tasks parked at
-- checkpoints inside its scope. Every pause is captured with the scheduler
-- and restored, here and in the next process, and each copy finishes with
-- the uninterrupted result. A task parked inside a wrapped coroutine cannot
-- be rebuilt, nor can a timer a sleeping task waits on travel, and each
-- capture says so.
function M.parkedTasksResumeFromCoreCheckpoints()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.taskcheckpoints"}, outDir = "build",
}}}}
]],
        [
            "src/nupp/internal/taskcheckpoints.nupp"
        ] = [[
module nupp.internal.taskcheckpoints
local snapshot = require("nupp.vm.snapshot")

local progress = {count = 0}

local function game(): integer
    local total: integer = 0
    local answer: integer = 0
    do
        local scope = coroutine.scope()
        const first = scope:spawn(function(): integer
            for _ = 1, 4 do
                total += 1
                progress.count += 1
                coroutine.checkpoint()
            end

            return 17
        end)
        const second = scope:spawn(5, function(step: integer): integer
            for _ = 1, 4 do
                total += step
                progress.count += 1
                coroutine.checkpoint()
            end

            return 31
        end)
        answer = first:await() + second:await()
    end

    return answer + total
end

local function wrapped(): integer
    local answer: integer = 0
    do
        local scope = coroutine.scope()
        const task = scope:spawn(function(): integer
            local generator = coroutine.wrap(function(): integer
                for _ = 1, 4 do
                    progress.count += 1
                    coroutine.checkpoint()
                end

                return 9
            end)

            return generator() as integer
        end)
        answer = task:await()
    end

    return answer
end

local function sleeper(): integer
    local answer: integer = 0
    do
        local scope = coroutine.scope()
        const task = scope:spawn(function(): integer
            for _ = 1, 3 do
                coroutine.sleep(1)
            end

            return 4
        end)
        answer = task:await()
    end

    return answer
end

local function refusals(body: function(): integer, expected: integer, reasons: {string}): integer
    local thread = coroutine.create(body)
    local refused: integer = 0
    while true do
        local status = snapshot.stepThread(thread, 50)
        if status[1] == 1 then
            assert(status[2] == expected)
            break
        end
        local saved, problem = pcall(snapshot.saveThread, thread)
        if not saved then
            local known = false
            for _, reason in ipairs(reasons) do
                known = known or tostring(problem):find(reason, 1, true) ~= nil
            end
            assert(known, tostring(problem))
            refused += 1
        end
    end

    return refused
end

local function drive(thread: thread): integer
    for _ = 1, 100000 do
        local status = snapshot.stepThread(thread, 50)
        if status[1] == 1 then
            return status[2] as integer
        end
        assert(status[1] == 5, tostring(status[2]))
    end
    error("the game did not finish")
end

local input = io.open("tasks.bin", "rb")
if input == nil then
    assert(refusals(wrapped, 9, {
        "a paused chain must use coroutine.resume",
        "a coroutine frame waits on a call a checkpoint cannot resume",
    }) > 0)
    assert(refusals(sleeper, 4, {"a task or scope waits on a timer"}) > 0)
    const expected = drive(coroutine.create(game))
    -- For several quanta here the last pause falls inside the scope's close,
    -- a call its Destroy made, which no callsite records: the last capture
    -- of each quantum loads and runs on to the same answer.
    for quantum = 40, 60 do
        local thread = coroutine.create(game)
        local last: string? = nil
        while true do
            local status = snapshot.stepThread(thread, quantum)
            if status[1] == 1 then
                break
            end
            last = snapshot.saveThread(thread)
        end
        assert(drive(snapshot.loadThread(assert(last))) == expected)
    end
    progress.count = 0
    local original = coroutine.create(game)
    local captures: {string} = {}
    local parked: string? = nil
    while true do
        local status = snapshot.stepThread(original, 50)
        if status[1] == 1 then
            assert(status[2] == expected)
            break
        end
        captures[#captures + 1] = snapshot.saveThread(original)
        if parked == nil and progress.count > 2 and progress.count < 6 then
            parked = captures[#captures]
        end
    end
    assert(#captures > 4 and parked ~= nil)
    for _, bytes in ipairs(captures) do
        assert(drive(snapshot.loadThread(bytes)) == expected)
    end
    local file = assert(io.open("tasks.bin", "wb"))
    file:write(assert(parked))
    file:close()

    print("captured " .. tostring(expected))
else
    local bytes = input:read("*a") as string
    input:close()
    print("restored " .. tostring(drive(snapshot.loadThread(bytes))))
end
]],
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the task checkpoint binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "captured 72\n", "every pause captures and restores here: " .. saved)
    local restored, restoredOk = run(dir, EXECUTABLE)
    assert(restoredOk and restored == "restored 72\n", "a parked capture resumes in the next process: " .. restored)
    require("helpers.scratchdir").remove(dir)
end

-- A coroutine whose frames hold data on its data stacks (put there through
-- the runtime's probe, hostcalls.snapshotdatastack, until placement does),
-- checkpointed at a yield two frames deep. The bytes load here and, in the
-- next process, at other stack addresses, and each copy resumes to the
-- uninterrupted result.
function M.dataStacksResumeFromCoreCheckpoints()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.datastackcheckpoints"}, outDir = "build",
}}}}
]],
        [
            "src/nupp/internal/datastackcheckpoints.nupp"
        ] = [[
module nupp.internal.datastackcheckpoints
local snapshot = require("nupp.vm.snapshot")
const hostcalls = require("nupp.runtime.hostcalls")

const PUSH = 0
const VALUE = 1
const RAW = 2

local function sum(slot: any): integer
    const held = hostcalls.snapshotdatastack(VALUE, slot) as {integer}

    return held[1] + held[2] + held[3]
end

local function inner(seed: integer): integer
    local slot = hostcalls.snapshotdatastack(PUSH, {seed + 1, seed + 2, seed + 3})
    local count = hostcalls.snapshotdatastack(PUSH, seed * 7)
    coroutine.yield(2)
    collectgarbage("collect")

    return sum(slot) + (hostcalls.snapshotdatastack(RAW, count) as integer)
end

local function body(seed: integer): integer
    local slot = hostcalls.snapshotdatastack(PUSH, {seed, seed * 2, seed * 3})
    coroutine.yield(1)
    local deeper = inner(seed)
    local again = hostcalls.snapshotdatastack(PUSH, 100)

    return deeper + sum(slot) + (hostcalls.snapshotdatastack(RAW, again) as integer)
end

local function finish(thread: thread): integer
    local ok, value = coroutine.resume(thread)
    assert(ok and coroutine.status(thread) == "dead", tostring(value))

    return value as integer
end

local input = io.open("stacks.bin", "rb")
if input == nil then
    local original = coroutine.create(body)
    assert(coroutine.resume(original, 5))
    assert(coroutine.resume(original))
    local bytes = snapshot.saveThread(original)
    const expected = finish(original)
    original = nil
    collectgarbage("collect")
    assert(finish(snapshot.loadThread(bytes)) == expected)
    local file = assert(io.open("stacks.bin", "wb"))
    file:write(bytes)
    file:close()

    print("captured " .. tostring(expected))
else
    local bytes = input:read("*a") as string
    input:close()
    print("restored " .. tostring(finish(snapshot.loadThread(bytes))))
end
]],
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the data stack checkpoint binary builds: " .. built)
    local saved, savedOk = run(dir, EXECUTABLE)
    assert(savedOk and saved == "captured 186\n", "the checkpoint bytes restore here: " .. saved)
    local restored, restoredOk = run(dir, EXECUTABLE)
    assert(restoredOk and restored == "restored 186\n", "the checkpoint resumes in the next process: " .. restored)
    require("helpers.scratchdir").remove(dir)
end

return M
