local fixture = require("helpers.bundlefixture")
local NUPP = fixture.NUPP
local tempProject = fixture.tempProject
local run = fixture.run

local test = require("helpers.bundlefixture").test
local EXECUTABLE = require("helpers.bundlefixture").EXECUTABLE
local BUILT = require("helpers.bundlefixture").BUILT

local M = {}

function M.aStampedDedicatedWorkerExchangesChannelsBeforeReturning()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.serviceapp"}, outDir = "build",
    payloadOutput = "build/app.payload.lua",
}}}}
]],
        [
            "src/nupp/internal/servicejobs.nupp"
        ] = [[
module nupp.internal.servicejobs
local {type Sender, type Receiver} = require("nupp.workers.internal.channeltypes")
const heap = table.Array

export function bounceArray(
    takes values: affine(table.Array<int32>, heap.destroy)
): affine(table.Array<int32>, heap.destroy)
    return values
end

export function echo(value: integer): integer
    return value
end

export function service(takes incoming: Receiver<integer>, takes outgoing: Sender<integer>): integer
    local commands = incoming
    local events = outgoing
    local count: integer = 0
    while true do
        local kind, value = commands:receive()
        if kind == "closed" then return count end
        count += 1
        events:send(value * value)
    end
end

export function produce(takes outgoing: Sender<integer>): nil
    local events = outgoing
    local value: integer = 0
    while true do
        value += 1
        events:send(value)
    end
end

export function spin(takes outgoing: Sender<integer>, steps: integer): integer
    local events = outgoing
    events:send(1)
    local sum: integer = 0
    for index = 1, steps do
        sum += index % 97
    end
    print("worker continued after cancellation", sum)

    return sum
end

export function returnEndpoint(takes commands: Receiver<integer>): affine(Receiver<integer>)
    return commands
end
]],
        [
            "src/nupp/internal/serviceapp.nupp"
        ] = [[
module nupp.internal.serviceapp
local jobs = require("nupp.internal.servicejobs")
local channels = require("nupp.runtime.provider.channels") as any
local provider = require("nupp.runtime.workersprovider").provider as any
local native = require("nupp.workers.native") as any
local time = require("coroutine")
local clock = require("nupp.vm.clock")

-- The public API preserves both endpoint owners and the child's scope loan.
for _ = 1, 3 do
    local scope = coroutine.scope()
    local commands, requests = scope:channel<integer>(2, 64)
    local replies, events = scope:channel<integer>(1, 64)
    local child = scope:worker(requests, replies, jobs.service)
    for index = 1, 100 do
        commands:send(index)
        local kind, value = events:receive()
        assert(kind == "value" and value == index * index)
    end
    commands:close()
    events:close()
    assert(child:await() == 100)
    -- Let the thread end without polling: scope cleanup must still drive its join.
    clock.sleep(2)
end

do
    local scope = coroutine.scope()
    local sender, receiver = scope:channel<integer>(1, 64)
    local child = scope:spawn(function(): nil takes(sender)
        local output = sender
        output:send(17)
    end)
    local kind, value = receiver:receive()
    assert(kind == "value" and value == 17)
    child:await()
end

do
    local scope = coroutine.scope()
    local sender, receiver = scope:channel<affine(table.Array<uint8>, table.Array.destroy)>(1, 64)
    local first = table.Array.alloc(ffi.typeof<uint8>(), 4)
    sender:send(first)
    local second = table.Array.alloc(ffi.typeof<uint8>(), 4)
    local status, returned = sender:trysend(second)
    assert(status == "full")
    if status ~= "sent" then
        assert(returned.count == 4)
        own.drop(returned)
    end
    local kind, arrived = receiver:receive()
    if kind == "value" then
        assert(arrived.count == 4)
        own.drop(arrived)
    else
        error("the accepted array was lost")
    end
end

for _ = 1, 3 do
    local services = provider.openscope(nil, nil)
    local commands, requests = channels.create(services, 2, 64)
    local replies, events = channels.create(services, 1, 64)
    local child = services:worker(jobs.service, requests, replies)
    assert(not pcall(requests.tryreceive, requests))
    assert(not pcall(replies.trysend, replies, 1))
    for index = 1, 100 do
        commands:send(index)
        local kind, value = events:receive()
        assert(kind == "value" and value == index * index)
    end
    commands:close()
    events:close()
    assert(child:await() == 100)
    services:close()
    assert(provider.__registered(services) == 0)
    assert(#services.tasks == 0 and services.closed)
end

-- A blocked event publisher cannot prevent cancellation or its control reply.
do
    local services = provider.openscope(nil, nil)
    local output, events = channels.create(services, 1, 64)
    local child = services:worker(jobs.produce, output)
    local deadline = os.monotonic() + 1000
    while native.endpointReady(events._state.handle, 0) ~= 0 do
        assert(os.monotonic() < deadline)
        time.sleep(1)
    end
    assert(child:cancel())
    assert(not pcall(child.await, child))
    local kind, value = events:receive()
    assert(kind == "value" and value == 1)
    assert(events:receive() == "closed")
    events:close()
    services:close()
    assert(provider.__registered(services) == 0 and services.closed)
end

-- Cancellation reaches a worker inside a loop with no explicit checkpoint.
do
    local scope = coroutine.scope()
    local sender, receiver = scope:channel<integer>(1, 64)
    local child = scope:worker(sender, 30000000, jobs.spin)
    local status, value = receiver:receive()
    assert(status == "value" and value == 1)
    assert(child:cancel("test finished"))
    local ok, problem = pcall(function(): nil
        child:await()
    end)
    assert(not ok and coroutine.iscancelled(problem))
    assert(receiver:receive() == "closed")
end

-- The public guard also owns arguments when admission fails before handoff.
do
    local scope = coroutine.scope()
    local raw: any = @unsafe own.release(scope)
    local commands, requests = raw:channel(1, 64)
    raw:close()
    assert(not requests._state.closed)
    assert(not pcall(raw.worker, raw, jobs.returnEndpoint, requests))
    assert(requests._state.closed)
    commands:close()
    local values = table.Array.alloc(ffi.typeof<uint8>(), 4)
    local moved: any = @unsafe own.release(values)
    assert(not pcall(raw.work, raw, jobs.service, moved))
    assert(moved.closed)
end

-- Runtime checks back up the static scope and transfer restrictions.
do
    local services = provider.openscope(nil, nil)
    local sending, receiving = channels.create(services, 1, 64)
    sending:send("unread")
    services:close()
    assert(not pcall(receiving.tryreceive, receiving))
    assert(not pcall(sending.trysend, sending, 1))
    sending:close()
    receiving:close()
end

do
    local services = provider.openscope(nil, nil)
    local other = provider.openscope(nil, nil)
    local commands, requests = channels.create(other, 1, 64)
    local accepted, problem = pcall(services.worker, services, jobs.returnEndpoint, requests)
    assert(not accepted and tostring(problem):find("another scope", 1, true) ~= nil)
    assert(commands:trysend(1) == "closed")
    commands:close()
    other:close()
    services:close()
end

do
    local services = provider.openscope(nil, nil)
    local commands, requests = channels.create(services, 1, 64)
    local child = services:worker(jobs.returnEndpoint, requests)
    local accepted, problem = pcall(child.await, child)
    assert(not accepted and tostring(problem):find("channel endpoint", 1, true) ~= nil)
    assert(commands:trysend(1) == "closed")
    commands:close()
    services:close()
end
-- Empty and populated arrays preserve their layout and ownership in both directions.
for _, count in ipairs({0, 1, 31}) do
    local scope = coroutine.scope()
    local values = table.Array.alloc(ffi.typeof<int32>(), count)
    if count > 0 then
        local view = values:write()
        view[count] = count * 17
        own.drop(view)
    end
    values = scope:work(values, jobs.bounceArray):await()
    assert(values.count == count)
    if count > 0 then
        local view = values:read()
        assert(view[count] == count * 17)
    end
    own.drop(values)
end

-- Refuse a handoff after it takes the array, then reuse the same worker scope.
do
    local services = provider.openscope(nil, nil)
    local fork = services.raw.fork
    services.raw.fork = function(_: any, _: any, value: any): never
        local pending = native.messagePrepare(value)
        native.messageClose(pending)
        error("refused transfer")
    end
    local values = table.Array.alloc(ffi.typeof<int32>(), 4)
    local raw: any = @unsafe own.release(values)
    local accepted = pcall(services.spawn, services, jobs.bounceArray, raw)
    services.raw.fork = fork
    assert(not accepted and raw.closed)
    assert(services:spawn(jobs.echo, 17):await() == 17)
    services:close()
end

print("services-ok")
]],
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the service binary builds: " .. built)
    local output, ranOk = run(dir, EXECUTABLE)
    assert(ranOk and output == "services-ok\n", "dedicated channels move, communicate and settle: " .. output)
    require("helpers.scratchdir").remove(dir)
end

-- A coordinated checkpoint of a coroutine whose scope runs four dedicated
-- workers: one waiting on its inbound channel with two messages it sent
-- still queued; one asked to stop while it runs, which goes on until it is
-- stopped; and two joined by a channel the parent holds no end of, with a
-- message on it. The original and the restored copy each go on and see the
-- same: the queued messages, the waiter's answer, the spinner stopping, as
-- each copy's own worker is told to, and
-- settling as cancelled, and both messages between the pair. The copy's
-- workers and channels are new ones. Before it, a checkpoint of a coroutine
-- that reaches no worker leaves an unrelated pooled task alone, and one of a
-- worker parked inside a task of its own answers in time.
function M.aCoordinatedCheckpointRestoresDedicatedWorkers()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.checkpointapp"}, outDir = "build",
}}}}
]],
        [
            "src/nupp/internal/checkpointjobs.nupp"
        ] = [[
module nupp.internal.checkpointjobs
local {type Sender, type Receiver} = require("nupp.workers.internal.channeltypes")
local clock = require("nupp.vm.clock")

export function waiter(
    takes inbound: Receiver<integer>,
    takes outbound: Sender<integer>,
    takes ready: Sender<integer>
): integer
    local input = inbound
    local output = outbound
    local signal = ready
    output:send(10)
    output:send(20)
    signal:send(1)
    local kind, value = input:receive()
    if kind == "closed" then
        return -1
    end
    output:send((value as integer) * 3)

    return value as integer
end

-- Runs until it is stopped, or until a message comes.
export function spinner(takes inbound: Receiver<integer>, takes ready: Sender<integer>): integer
    local input = inbound
    local signal = ready
    signal:send(2)
    local kind, value = input:tryreceive()
    while kind == "empty" do
        kind, value = input:tryreceive()
    end

    return value as integer
end

export function sendPair(takes toB: Sender<integer>, takes go: Receiver<integer>, takes ready: Sender<integer>): integer
    local output = toB
    local start = go
    local signal = ready
    output:send(10)
    signal:send(3)
    local kind, _ = start:receive()
    output:send(25)

    return kind == "value" and 1 or 0
end

-- The messages from its pair it saw in about five seconds, as count * 100
-- plus their sum.
export function takePair(takes fromA: Receiver<integer>, takes go: Receiver<integer>, takes ready: Sender<integer>): integer
    local input = fromA
    local start = go
    local signal = ready
    signal:send(4)
    local _ = start:receive()
    local sum: integer = 0
    local count: integer = 0
    for _ = 1, 5000 do
        local kind, value = input:tryreceive()
        if kind == "value" then
            sum += value as integer
            count += 1
            if count == 2 then
                break
            end
        else
            clock.sleep(1)
        end
    end

    return count * 100 + sum
end

export function echoOne(takes inbound: Receiver<integer>): integer
    local input = inbound
    local kind, value = input:receive()

    return kind == "value" and value as integer or -1
end

-- Parks inside a task of its own until a message comes.
export function nested(takes inbound: Receiver<integer>, takes ready: Sender<integer>): integer
    local input = inbound
    local signal = ready
    local answer: integer = 0
    signal:send(5)
    do
        local scope = coroutine.scope()
        local task = scope:spawn(function(): integer takes(input)
            local held = input
            local kind, value = held:receive()
            return kind == "value" and value as integer or -1
        end)
        answer = task:await()
    end

    return answer
end
]],
        [
            "src/nupp/internal/checkpointapp.nupp"
        ] = [[
module nupp.internal.checkpointapp
local jobs = require("nupp.internal.checkpointjobs")
local snapshot = require("nupp.vm.snapshot")
local lanes = require("nupp.runtime.workerlanes")
local clock = require("nupp.vm.clock")
local cancellation = require("nupp.suspension.cancellation") as any

local progress: any = {ready = false}

local function drive(thread: thread, stopAtReady: boolean): any
    for _ = 1, 1000000 do
        local status = snapshot.stepThread(thread, 500)
        if status[1] == 1 then
            return status[2]
        end
        assert(status[1] == 5, tostring(status[2]))
        if stopAtReady and progress.ready then
            return nil
        end
    end
    error("the checkpoint program did not finish")
end

local function settle(): integer
    local spin: integer = 0
    for index = 1, 20000 do
        spin += index % 7
    end

    return spin
end

-- A checkpoint that reaches no worker leaves a pooled task alone.
do
    local scope = coroutine.scope()
    local toPooled, pooledIn = scope:channel<integer>(1, 64)
    local pooled = scope:work(pooledIn, jobs.echoOne)
    local saved, problem = pcall(snapshot.saveThread, coroutine.create(function(): integer
        return 1
    end))
    toPooled:send(4)
    print("unrelated", saved, saved or problem, pooled:await())
end

-- A checkpoint of a worker parked inside a task of its own answers in time,
-- and the worker goes on.
local function nestedMain(): string
    local answer: string = ""
    do
        local scope = coroutine.scope()
        local toNested, nestedIn = scope:channel<integer>(1, 64)
        local nestedReady, nestedReadyIn = scope:channel<integer>(1, 64)
        local worker = scope:worker(nestedIn, nestedReady, jobs.nested)
        assert(nestedReadyIn:receive() == "value")
        -- The worker's task is parked by now.
        clock.sleep(200)
        progress.ready = true
        local _ = settle()
        toNested:send(5)
        answer = tostring(worker:await())
    end

    return answer
end

do
    progress.ready = false
    local thread = coroutine.create(nestedMain)
    assert(drive(thread, true) == nil)
    -- Where there is a wake descriptor (not Windows), the task's wait parks
    -- inside one slice and the checkpoint is refused for it. On Windows the
    -- wait polls on a timer, its slices end, and the worker answers the
    -- pause: its continuation is refused, stopped either inside the
    -- scheduler's poll or with the poll's timer set.
    local windows = package.config:sub(1, 1) == "\\"
    local expectedRefusals: {string} = windows and {
        "could not be captured: src/nupp/runtime/provider/coresnapshot.nupp:73: snapshot: a coroutine frame waits on a call a checkpoint cannot resume",
        "could not be captured: snapshot: the game's tasks cannot be captured: a task or scope waits on a timer"
    } or {"did not stop for the checkpoint: it waits inside a task of its own"}
    -- A second checkpoint, at once, finds the worker still holding the
    -- first's pause and resume, or stopping again, and is refused too.
    local refusals: integer = 0
    for _ = 1, 2 do
        local saved, problem = pcall(snapshot.saveThread, thread)
        local known = false
        for _, refusal in ipairs(expectedRefusals) do
            known = known or tostring(problem):find(refusal, 1, true) ~= nil
        end
        if not saved and known then
            refusals += 1
        end
    end
    print("nested", refusals, drive(thread, false))
end

local function main(): string
    local answer: string = ""
    do
        local scope = coroutine.scope()
        local toWaiter, waiterIn = scope:channel<integer>(2, 1024)
        local waiterOut, fromWaiter = scope:channel<integer>(4, 1024)
        local waiterReady, waiterReadyIn = scope:channel<integer>(1, 1024)
        local toSpinner, spinnerIn = scope:channel<integer>(1, 1024)
        local spinnerReady, spinnerReadyIn = scope:channel<integer>(1, 1024)
        local toB, fromA = scope:channel<integer>(4, 1024)
        local goA, startA = scope:channel<integer>(1, 64)
        local goB, startB = scope:channel<integer>(1, 64)
        local readyA, readyAIn = scope:channel<integer>(1, 64)
        local readyB, readyBIn = scope:channel<integer>(1, 64)
        local waiting = scope:worker(waiterIn, waiterOut, waiterReady, jobs.waiter)
        local spinning = scope:worker(spinnerIn, spinnerReady, jobs.spinner)
        local sending = scope:worker(toB, startA, readyA, jobs.sendPair)
        local taking = scope:worker(fromA, startB, readyB, jobs.takePair)
        local before = (waiting as any).task.id as integer
        assert(waiterReadyIn:receive() == "value" and spinnerReadyIn:receive() == "value")
        assert(readyAIn:receive() == "value" and readyBIn:receive() == "value")
        -- The request to stop is made, and the worker not yet told: the
        -- checkpoint holds the request, and only the original's worker is
        -- told once it is taken. A restore must ask its own worker.
        local held = (spinning as any).task
        held.requested = true
        held.cancelled = cancellation.create("worker task", "checkpoint test")
        progress.spinning = held
        progress.ready = true
        local spin = settle()
        local k1, v1 = fromWaiter:tryreceive()
        local k2, v2 = fromWaiter:tryreceive()
        local k3, _ = fromWaiter:tryreceive()
        toWaiter:send(7)
        local k4, v4 = fromWaiter:receive()
        -- A spinner not asked to stop runs until a message comes.
        local stopped = false
        for _ = 1, 500 do
            if spinning:isdone() then
                stopped = true
                break
            end
            clock.sleep(10)
        end
        if not stopped then
            local _ = toSpinner:trysend(1)
        end
        local settled, problem = pcall(function(): integer
            return spinning:await()
        end)
        goA:send(1)
        goB:send(1)
        local moved = (waiting as any).task.id ~= before
        answer = table.concat({
            tostring(k1), tostring(v1), tostring(k2), tostring(v2), tostring(k3),
            tostring(k4), tostring(v4), tostring(waiting:await()), spinning:status(),
            tostring(stopped), tostring(settled), tostring(problem),
            -- The worker itself was stopped, not ended by a failure.
            tostring(tostring(held.ending):find("was cancelled", 1, true) ~= nil),
            tostring(spin),
            tostring(sending:await()), tostring(taking:await()), tostring(moved)
        }, " ")
    end

    return answer
end

progress.ready = false
local original = coroutine.create(main)
assert(drive(original, true) == nil)
local copy = snapshot.loadThread(snapshot.saveThread(original))
lanes.cancel(progress.spinning.id)
print(drive(original, false))
print(drive(copy, false))
assert(not lanes.inworker())
]],
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the checkpoint binary builds: " .. built)
    -- Without its fixes the program hangs: a bound turns that into a failure.
    local bounded = package.config:sub(1, 1) == "/" and "perl -e 'alarm 120; exec @ARGV' " .. EXECUTABLE or EXECUTABLE
    local output, ranOk = run(dir, bounded)
    local cancelled = "nupp: worker task was cancelled: checkpoint test"
    local same = "value 10 value 20 empty value 21 7 cancelled true false " .. cancelled .. " true 59998 1 235 "
    local expected = "unrelated\ttrue\ttrue\t4\nnested\t2\t5\n" .. same .. "false\n" .. same .. "true\n"
    assert(ranOk and output == expected, "a restored copy's dedicated workers go on as the original's do: " .. output)
    require("helpers.scratchdir").remove(dir)
end

return M
