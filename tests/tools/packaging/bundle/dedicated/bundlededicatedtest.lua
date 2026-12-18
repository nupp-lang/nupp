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
    os.execute("rm -rf '" .. dir .. "'")
end

-- A coordinated checkpoint of a coroutine whose scope runs two dedicated
-- workers: one waiting on its inbound channel with two messages it sent
-- still queued, one asked to stop while it spins with no checkpoint. The
-- original and the restored copy each go on and see the same: the queued
-- messages, the waiter's answer, and the spinner settling as cancelled at
-- its next checkpoint. The copy's workers and channels are new ones.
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
local taskcalls = require("nupp.runtime.taskcalls") as any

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

export function spinner(takes inbound: Receiver<integer>, takes ready: Sender<integer>): integer
    local input = inbound
    local signal = ready
    signal:send(2)
    -- Held in one slice, deaf to wakes, while its parent asks it to stop
    -- and checkpoints.
    taskcalls.sleep(300)
    local kind, value = input:tryreceive()
    while kind == "empty" do
        kind, value = input:tryreceive()
    end

    return value as integer
end
]],
        [
            "src/nupp/internal/checkpointapp.nupp"
        ] = [[
module nupp.internal.checkpointapp
local jobs = require("nupp.internal.checkpointjobs")
local snapshot = require("nupp.vm.snapshot")
local lanes = require("nupp.runtime.workerlanes")

local progress = {ready = false}

local function main(): string
    local answer: string = ""
    do
        local scope = coroutine.scope()
        local toWaiter, waiterIn = scope:channel<integer>(2, 1024)
        local waiterOut, fromWaiter = scope:channel<integer>(4, 1024)
        local waiterReady, waiterReadyIn = scope:channel<integer>(1, 1024)
        local toSpinner, spinnerIn = scope:channel<integer>(1, 1024)
        local spinnerReady, spinnerReadyIn = scope:channel<integer>(1, 1024)
        local waiting = scope:worker(waiterIn, waiterOut, waiterReady, jobs.waiter)
        local spinning = scope:worker(spinnerIn, spinnerReady, jobs.spinner)
        local before = (waiting as any).task.id as integer
        assert(waiterReadyIn:receive() == "value" and spinnerReadyIn:receive() == "value")
        assert(spinning:cancel("checkpoint test"))
        progress.ready = true
        local spin: integer = 0
        for index = 1, 20000 do
            spin += index % 7
        end
        local k1, v1 = fromWaiter:tryreceive()
        local k2, v2 = fromWaiter:tryreceive()
        local k3, _ = fromWaiter:tryreceive()
        toWaiter:send(7)
        local k4, v4 = fromWaiter:receive()
        local _ = toSpinner:trysend(1)
        local settled, problem = pcall(function(): integer
            return spinning:await()
        end)
        local moved = (waiting as any).task.id ~= before
        answer = table.concat({
            tostring(k1), tostring(v1), tostring(k2), tostring(v2), tostring(k3),
            tostring(k4), tostring(v4), tostring(waiting:await()), spinning:status(),
            tostring(settled), tostring(problem), tostring(spin), tostring(moved)
        }, " ")
    end

    return answer
end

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

local original = coroutine.create(main)
assert(drive(original, true) == nil)
local copy = snapshot.loadThread(snapshot.saveThread(original))
print(drive(original, false))
print(drive(copy, false))
assert(not lanes.inworker())
]],
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the checkpoint binary builds: " .. built)
    local output, ranOk = run(dir, EXECUTABLE)
    local cancelled = "nupp: worker task was cancelled: checkpoint test"
    local same = "value 10 value 20 empty value 21 7 cancelled false " .. cancelled .. " 59998 "
    assert(
        ranOk and output == same .. "false\n" .. same .. "true\n",
        "a restored copy's dedicated workers go on as the original's do: " .. output
    )
    os.execute("rm -rf '" .. dir .. "'")
end

return M
