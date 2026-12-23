local fixture = require("helpers.bundlefixture")
local NUPP = fixture.NUPP
local tempProject = fixture.tempProject
local run = fixture.run

local test = require("helpers.bundlefixture").test
local EXECUTABLE = require("helpers.bundlefixture").EXECUTABLE
local BUILT = require("helpers.bundlefixture").BUILT

local regex = require("regex")
local GENERATIONPATTERN = regex.compile([[app\.core/([A-Fa-f0-9]+)]])
local SEENPATTERN = regex.compile([[^channels-ok\nchannel-stress-ok\t([0-9]+)\t([A-Za-z]+)\t([A-Za-z]+)\n$]])
local CHANNELSCHANNELPATTERN = regex.compile([[^channels-ok\nchannel-stress-ok\t4\t[A-Za-z]+\t[A-Za-z]+\n$]])

local M = {}

-- The worker channel contract under collection at every allocation and
-- interleaved collection, with a randomized schedule: the channel program
-- below, then for each seed the stress cases. Each seed picks the channel
-- bounds, message sizes, the order of the cases, and where the program's
-- tasks checkpoint or yield, while the worker threads interleave as the OS
-- runs them. A failure names its seed.
local STRESS_JOBS = [==[
module nupp.internal.stressjobs

local {type Sender, type Receiver} = require("nupp.workers.internal.channeltypes")

-- The next step of a worker's own seeded sequence: workers share no
-- random state with their parent.
local function step(state: integer): integer
    return (state * 1103515245 + 12345) % 2147483648
end

-- Checkpoints, yields to the other tasks or goes straight on, as `state`
-- picks.
local function jitter(state: integer): nil
    local pick = state % 3
    if pick == 0 then
        coroutine.checkpoint()
    elseif pick == 1 then
        coroutine.sleep(0)
    end
end

-- Answers each command with its upper-case copy until the commands close,
-- keeping every command it received, which must survive the collections
-- until it checks them: the count it answered.
export function pump(takes incoming: Receiver<string>, takes outgoing: Sender<string>, seed: integer): integer
    local commands = incoming
    local events = outgoing
    local state = seed
    local kept: {string} = {}
    while true do
        state = step(state)
        jitter(state // 7)
        local kind, value = commands:receive()
        if kind == "closed" then
            break
        end
        local text = value as string
        kept[#kept + 1] = text
        events:send(text:upper())
    end
    for index, text in ipairs(kept) do
        assert(text:match("^(%d+):") == tostring(index), "a kept command changed")
    end
    events:close()

    return #kept
end

-- Whether a table nothing holds is gone after a few more allocations with
-- no explicit collection, as it is when every allocation collects.
export function collects(): boolean
    local weak = setmetatable({}, {__mode = "v"}) as {any}
    weak[1] = {}
    local filler: {any} = {}
    for index = 1, 50 do
        filler[index] = {index}
    end

    return weak[1] == nil
end

-- Signals that it runs, then counts until it is cancelled at a checkpoint.
export function spin(takes outgoing: Sender<integer>): integer
    local events = outgoing
    events:send(1)
    local count: integer = 0
    while count >= 0 do
        coroutine.checkpoint()
        count += 1
    end

    return count
end

-- Signals that it runs, then waits for a command that never comes.
export function hold(takes incoming: Receiver<integer>, takes outgoing: Sender<integer>): integer
    local commands = incoming
    local events = outgoing
    events:send(1)
    local kind = commands:receive()

    return kind == "closed" and 0 or 1
end
]==]

local STRESS_APP = [==[
module nupp.internal.stressapp

local jobs = require("nupp.internal.stressjobs")
local channels = require("nupp.runtime.provider.channels") as any
local provider = require("nupp.runtime.workersprovider").provider as any

-- The seeds to run: the first and how many, from the command line.
local arguments = (_G as any).arg as {string}
local FIRST_SEED = math.tointeger(tonumber(arguments[1] or "1")) or 1
local SEEDS = math.tointeger(tonumber(arguments[2] or "1")) or 1

-- Checkpoints, yields to the other tasks or goes straight on, at random.
local function jitter(): nil
    local pick = math.random(3)
    if pick == 1 then
        coroutine.checkpoint()
    elseif pick == 2 then
        coroutine.sleep(0)
    end
end

-- Whether the bridge has let go of the endpoint `handle` names.
local function released(handle: integer): boolean
    return channels.direction(handle) < 0
end

-- A channel refuses a message past either bound, hands a refused one back
-- intact, and delivers what it took in order.
local function bounds(): nil
    local services = provider.openscope(nil, nil)
    local messages = math.random(1, 4)
    local sender, receiver = channels.create(services, messages, 4096)
    local sent: {string} = {}
    for index = 1, messages do
        local text = tostring(index) .. string.rep("m", math.random(0, 40))
        assert(sender:trysend(text) == "sent", "a message under both bounds is taken")
        sent[#sent + 1] = text
    end
    local extra = string.rep("e", math.random(1, 40))
    local status, unsent = sender:trysend(extra)
    assert(status == "full" and unsent == extra, "the count bound refuses and returns the message")
    for _, text in ipairs(sent) do
        jitter()
        local kind, value = receiver:tryreceive()
        assert(kind == "value" and value == text, "messages arrive in order")
    end
    assert(receiver:tryreceive() == "empty")

    local bytes = math.random(64, 256)
    local small, large = channels.create(services, 64, bytes)
    assert(not pcall(small.trysend, small, string.rep("x", bytes + 1)), "an oversized message is refused")
    local piece = string.rep("p", bytes // 4)
    local taken = 0
    while small:trysend(piece) == "sent" do
        taken += 1
        assert(taken < 64, "the byte bound refuses before the count bound")
    end
    assert(taken >= 1, "a message that fits is taken")
    local kind, value = large:tryreceive()
    assert(kind == "value" and value == piece)
    assert(small:trysend(piece) == "sent", "a receive makes room for one more")
    for _ = 1, taken do
        assert(large:tryreceive() == "value")
    end
    assert(large:tryreceive() == "empty")
    small:close()
    assert(large:tryreceive() == "closed", "a closed sender ends the stream once drained")
    local handles = {sender._state.handle, receiver._state.handle, small._state.handle, large._state.handle}
    sender:close()
    receiver:close()
    large:close()
    for _, handle in ipairs(handles) do
        assert(released(handle), "a closed endpoint is released")
    end
    services:close()
end

-- Endpoints moved to a dedicated worker keep their direction there and stop
-- working here, while two tasks here exchange messages with it in a random
-- order and every message held on either side survives the collections.
local function exchange(): nil
    local services = provider.openscope(nil, nil)
    local commands, requests = channels.create(services, math.random(1, 3), 4096)
    local replies, events = channels.create(services, math.random(1, 3), 4096)
    local handles = {commands._state.handle, requests._state.handle, replies._state.handle, events._state.handle}
    local child = services:worker(jobs.pump, requests, replies, math.random(1, 1000000))
    assert(not pcall(requests.tryreceive, requests), "a moved receiver is refused where it was")
    assert(not pcall(replies.trysend, replies, "x"), "a moved sender is refused where it was")
    local forged: any = setmetatable({_state = commands._state}, getmetatable(commands))
    assert(not pcall(forged.trysend, forged, "x"), "a forged endpoint is refused")
    local count = math.random(20, 60)
    local sent: {string} = {}
    local got: {string} = {}
    do
        local tasks = coroutine.scope()
        tasks:spawn(function(): nil
            for index = 1, count do
                jitter()
                local text = tostring(
                    index
                ) .. ":" .. string.rep(string.char(96 + math.random(26)), math.random(0, 300))
                sent[index] = text
                commands:send(text)
            end
            commands:close()
        end)
        tasks:spawn(function(): nil
            while true do
                jitter()
                local kind, value = events:receive()
                if kind == "closed" then
                    break
                end
                got[#got + 1] = value
            end
            events:close()
        end)
    end
    assert(child:await() == count, "the worker answered every command")
    assert(#got == count, "every answer arrived")
    for index, text in ipairs(got) do
        assert(text == sent[index]:upper(), "answers arrive in order and intact")
    end
    for _, handle in ipairs(handles) do
        assert(released(handle), "every endpoint is released once both sides end")
    end
    services:close()
    assert(provider.__registered(services) == 0 and #services.tasks == 0)
end

-- Collection closes an endpoint nothing holds, and closing a scope closes
-- and refuses the endpoints still held outside it.
local function teardown(): nil
    local services = provider.openscope(nil, nil)

    local function abandon(keepSender: boolean): any
        local sender, receiver = channels.create(services, 2, 64)
        assert(sender:trysend("queued") == "sent")
        return keepSender and sender or receiver
    end

    local receiver = abandon(false)
    local sender = abandon(true)
    collectgarbage()
    collectgarbage()
    local kind, value = receiver:tryreceive()
    assert(kind == "value" and value == "queued", "an abandoned sender's message stays")
    assert(receiver:tryreceive() == "closed", "collection closed the abandoned sender")
    local status, unsent = sender:trysend("unsent")
    assert(status == "closed" and unsent == "unsent", "collection closed the abandoned receiver")
    receiver:close()
    sender:close()

    local outer, inner = channels.create(services, 1, 64)
    assert(outer:trysend("unread") == "sent")
    local handles = {outer._state.handle, inner._state.handle}
    services:close()
    assert(not pcall(inner.tryreceive, inner), "a receiver is refused once its scope closed")
    assert(not pcall(outer.trysend, outer, "late"), "a sender is refused once its scope closed")
    for _, handle in ipairs(handles) do
        assert(released(handle), "closing the scope released its endpoints")
    end
    assert(not pcall(channels.create, services, 1, 64), "a closed scope makes no channel")
end

-- A worker cancelled at a checkpoint or in a wait settles as cancelled and
-- closes its endpoints, and a task cancelled in a send leaves nothing queued.
local function cancellation(): nil
    local services = provider.openscope(nil, nil)
    local output, started = channels.create(services, 1, 64)
    local spinner = services:worker(jobs.spin, output)
    assert(started:receive() == "value")
    jitter()
    assert(spinner:cancel("checkpoint"))
    local ok, problem = pcall(spinner.await, spinner)
    assert(not ok and coroutine.iscancelled(problem), "a checkpoint ends a cancelled worker")
    assert(started:receive() == "closed", "a cancelled worker closes its sender")
    started:close()

    local commands, requests = channels.create(services, 1, 64)
    local signal, ready = channels.create(services, 1, 64)
    local holder = services:worker(jobs.hold, requests, signal)
    assert(ready:receive() == "value")
    jitter()
    assert(holder:cancel("wait"))
    ok, problem = pcall(holder.await, holder)
    assert(not ok and coroutine.iscancelled(problem), "a cancelled wait ends the worker")
    local status, unsent = commands:trysend(7)
    assert(status == "closed" and unsent == 7, "a cancelled worker closes its receiver")
    commands:close()
    ready:close()

    local sender, receiver = channels.create(services, 1, 64)
    assert(sender:trysend(1) == "sent")
    local began, entered = channels.create(services, 1, 64)
    do
        local tasks = coroutine.scope()
        local child = tasks:spawn(function(): nil
            began:send(true)
            sender:send(2)
        end)
        assert(entered:receive() == "value")
        jitter()
        child:cancel()
    end
    local kind, value = receiver:tryreceive()
    assert(kind == "value" and value == 1)
    assert(receiver:tryreceive() == "empty", "a cancelled send queued nothing")
    for _, endpoint in ipairs({sender, receiver, began, entered}) do
        endpoint:close()
    end
    services:close()
    assert(provider.__registered(services) == 0)
end

local CASES = {bounds, exchange, teardown, cancellation}
for seed = FIRST_SEED, FIRST_SEED + SEEDS - 1 do
    math.randomseed(seed)
    -- Every seed runs the cases in an order of its own, and a failure names
    -- the seed that reproduces it.
    local order = {1, 2, 3, 4}
    for index = #order, 2, -1 do
        local other = math.random(index)
        order[index], order[other] = order[other], order[index]
    end
    local ok, problem = pcall(function(): nil
        for _, case in ipairs(order) do
            CASES[case]()
        end
    end)
    if not ok then
        error("seed " .. tostring(seed) .. ": " .. tostring(problem), 0)
    end
end
-- Whether the workers collect at every allocation too, which the test
-- that runs this checks against the mode it asked for.
local services = provider.openscope(nil, nil)
local workerCollects = services:worker(jobs.collects):await()
services:close()
print("channel-stress-ok", SEEDS, jobs.collects(), workerCollects)
]==]

-- A word of the bridge's input, little-endian.
local function word(value)
    local bytes = {}
    for at = 0, 7 do
        bytes[at + 1] = string.char((value >> (at * 8)) & 255)
    end

    return table.concat(bytes)
end

-- The pull request lane runs a sample of seeds. The nightly run, which
-- GitHub names `schedule`, sweeps more from a first seed that moves each
-- day. A run past its cap, in seconds, is killed and fails. On a loaded
-- ARM64 Mac the sample's runs took 5 s and 2 s, and the nightly's 90 s
-- and 47 s, so each cap is at least twelve times its run.
local NIGHTLY = os.getenv("GITHUB_EVENT_NAME") == "schedule"
local DAY = os.time() // 86400
local STRESS_RUNS = NIGHTLY
    and {
        {mode = 1, first = DAY * 1000 + 1, seeds = 150, cap = 1200},
        {mode = 2, first = DAY * 1000 + 1, seeds = 300, cap = 600},
    }
    or {{mode = 1, first = 1, seeds = 6, cap = 120}, {mode = 2, first = 1, seeds = 6, cap = 60}}

-- Runs the built channel program's stress cases under each collection mode
-- of STRESS_RUNS. Windows packages the bridge with its bundle, which then
-- takes no input words, and has no perl to bound a run; the collector and
-- the channel provider are the same Nupp there.
local function stressRuns(dir)
    if package.config:sub(1, 1) == "\\" then
        return
    end
    -- The launcher names the bundle. The bridge beside it takes the input
    -- words that ask for a collection mode, as tests/core/guests/run.lua
    -- writes them, and its workers inherit them (native/corebridge/main.c).
    local launcher = assert(io.open(dir .. "/build/app", "rb"))
    local generation = assert(GENERATIONPATTERN:find((launcher:read("*a")))?.:get(1))
    launcher:close()
    local bundle = "build/app.core/" .. generation
    for _, stress in ipairs(STRESS_RUNS) do
        local input = dir .. "/stress-" .. stress.mode .. ".bin"
        local file = assert(io.open(input, "wb"))
        file:write(word(-1) .. word(0) .. word(stress.mode))
        file:close()
        local began = os.time()
        local printed, stressedOk = run(
            dir,
            (
                "perl -e 'alarm shift; exec @ARGV or die \"exec: $!\"' %d %s/runtime %s/app.bundle '%s' /dev/null %d %d"
            ):format(stress.cap, bundle, bundle, input, stress.first, stress.seeds)
        )
        local took = os.time() - began
        -- Collection at every allocation takes a table nothing holds at
        -- once, in the workers as here. Interleaved collection may or may
        -- not reach it, by thread timing, so mode 2 checks only the count.
        local seenmatch = SEENPATTERN:find(printed)
        local seen, mainCollects, workerCollects = seenmatch?.:get(1), seenmatch?.:get(2), seenmatch?.:get(3)
        local collectsOk = stress.mode ~= 1 or (mainCollects == "true" and workerCollects == "true")
        assert(
            stressedOk and seen == tostring(stress.seeds) and collectsOk,
            (
                "the contract holds under collection mode %d, seeds %d to %d, in %ds of its %ds cap: %s"
            ):format(stress.mode, stress.first, stress.first + stress.seeds - 1, took, stress.cap, printed)
        )
    end
end

function M.aStampedBinaryParksChannelWaitsWithoutBlockingSiblingTasks()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.channelapp"}, outDir = "build",
    payloadOutput = "build/app.payload.lua",
}}}}
]],
        [
            "src/nupp/internal/channelapp.nupp"
        ] = [[
module nupp.internal.channelapp
local channels = require("nupp.runtime.provider.channels") as any
local storage = require("nupp.runtime.provider.workers") as any
local tasks = require("coroutine")
local allocators = require("bytes.allocator")

-- Byte bounds can refuse before the message-count bound, and nil is data.
do
    local sender, receiver = channels.create({}, 2, 10)
    assert(sender:trysend("123") == "sent")
    local status, unsent = sender:trysend("456")
    assert(status == "full" and unsent == "456")
    local kind, value = receiver:tryreceive()
    assert(kind == "value" and value == "123")
    assert(sender:trysend(nil) == "sent")
    assert(sender:trysend(nil) == "sent")
    assert(sender:trysend(nil) == "full")
    local oversized = pcall(sender.trysend, sender, string.rep("x", 100))
    assert(not oversized)
    local forged = setmetatable({}, getmetatable(sender))
    assert(not pcall(sender.trysend, forged, 1))
    sender:close()
    kind, value = receiver:receive()
    assert(kind == "value" and value == nil)
    kind, value = receiver:receive()
    assert(kind == "value" and value == nil)
    assert(receiver:receive() == "closed")
    receiver:close()
end

-- Without a scope, collection closes each abandoned endpoint.
do
    local function abandonedSender(): any
        local sender, receiver = channels.create({}, 2, 64)
        assert(sender:trysend("queued") == "sent")
        return receiver
    end

    local function abandonedReceiver(): any
        local sender, receiver = channels.create({}, 2, 64)
        assert(sender:trysend("queued") == "sent")
        assert(receiver ~= nil)
        return sender
    end

    local receiver = abandonedSender()
    local sender = abandonedReceiver()
    collectgarbage()
    collectgarbage()
    local kind, value = receiver:tryreceive()
    assert(kind == "value" and value == "queued")
    assert(receiver:tryreceive() == "closed")
    local status, unsent = sender:trysend("unsent")
    assert(status == "closed" and unsent == "unsent")
    receiver:close()
    sender:close()
end

-- A refused move returns a usable owner; acceptance transfers it exactly once.
do
    local sender, receiver = channels.create({}, 1, 128)
    assert(sender:trysend(nil) == "sent")
    local buffer = table.Array.alloc(ffi.typeof<uint8>(), 4)
    do local writing = buffer:write(); writing[1] = 23 end
    local raw: any = @unsafe own.release(buffer)
    local status, unsent = sender:trysend(raw)
    assert(status == "full" and raw.closed)
    assert(unsent:read():get(1) == 23)
    assert(receiver:receive() == "value")
    assert(sender:trysend(unsent) == "sent" and unsent.closed)
    local kind, arrived = receiver:receive()
    assert(kind == "value" and arrived:read():get(1) == 23)
    storage.channeldrop(arrived)
    local published = bytes.SharedBytes.copy("a\0b")
    assert(sender:trysend(published) == "sent")
    kind, arrived = receiver:receive()
    assert(kind == "value" and arrived:tostring() == "a\0b")
    assert(published:tostring() == "a\0b")
    local large = bytes.SharedBytes.copy(string.rep("x", 4096))
    assert(not pcall(sender.send, sender, large:slice(0, 1)))
    receiver:close()
    local refused = table.Array.alloc(ffi.typeof<uint8>(), 4)
    status, unsent = sender:trysend(@unsafe own.release(refused))
    assert(status == "closed" and unsent.count == 4)
    storage.channeldrop(unsent)
    sender:close()
end

-- A custom allocator cannot move its block, even into a full queue. The
-- validation leaves the owners intact, and a failed consuming send drops them.
do
    local arena = allocators.arena(64)
    local sender, receiver = channels.create({}, 1, 128)
    assert(sender:trysend(1) == "sent")
    local ordinary = table.Array.alloc(ffi.typeof<uint8>(), 4)
    local custom = table.Array.alloc(ffi.typeof<uint8>(), 4, allocator = arena)
    local systemArray: any = @unsafe own.release(ordinary)
    local arenaArray: any = @unsafe own.release(custom)
    local message: any = {systemArray, arenaArray}
    local okay, problem = pcall(channels.prepare, message)
    assert(not okay and tostring(problem):find("allocator-backed storage", 1, true))
    assert(not systemArray.closed and not arenaArray.closed)
    assert(not pcall(arena.reset, arena))
    okay, problem = pcall(sender.trysend, sender, message)
    assert(not okay and tostring(problem):find("allocator-backed storage", 1, true))
    assert(systemArray.closed and arenaArray.closed)
    arena:reset()
    local kind, received = receiver:tryreceive()
    assert(kind == "value" and received == 1)
    assert(receiver:tryreceive() == "empty")
    sender:close()
    receiver:close()
    arena:close()
end

local observed = 0
do local scope = tasks.scope(2, 1000) ;
    local sender, receiver = channels.create({}, 1, 64)
    scope:spawn(function(): nil
        for index = 1, 100 do sender:send(index) end
        sender:close()
    end)
    scope:spawn(function(): nil
        while true do
            local kind, value = receiver:receive()
            if kind == "closed" then break end
            observed += 1
            assert(value == observed)
        end
        receiver:close()
    end)
end
assert(observed == 100)

-- Cancellation removes a parked subscription without accepting its pending send.
for _, sending in ipairs({false, true}) do
    local sender, receiver = channels.create({}, 1, 64)
    if sending then sender:send(1) end
    local entered = false
    local began, started = channels.create({}, 1, 64)
    do local scope = tasks.scope(1, 1000) ;
        local child = scope:spawn(function(): nil
            entered = true
            began:send(true)
            if sending then sender:send(2) else receiver:receive() end
        end)
        assert(started:receive() == "value")
        assert(entered)
        child:cancel()
    end
    began:close()
    started:close()
    if sending then
        local kind, value = receiver:tryreceive()
        assert(kind == "value" and value == 1)
    end
    assert(receiver:tryreceive() == "empty")
    sender:close()
    receiver:close()
end

-- An allocator-backed send fails before it can park at the cancellation point.
do
    local arena = allocators.arena(64)
    local sender, receiver = channels.create({}, 1, 128)
    local began, started = channels.create({}, 1, 64)
    assert(sender:trysend(1) == "sent")
    local rejected = false
    do local scope = tasks.scope(1, 1000) ;
        local child = scope:spawn(function(): nil
            local custom = table.Array.alloc(ffi.typeof<uint8>(), 4, allocator = arena)
            local raw: any = @unsafe own.release(custom)
            began:send(true)
            local okay, problem = pcall(sender.send, sender, raw)
            rejected = not okay and tostring(problem):find("allocator-backed storage", 1, true) ~= nil and raw.closed
        end)
        assert(started:receive() == "value")
        child:cancel()
    end
    assert(rejected)
    arena:reset()
    local kind, received = receiver:tryreceive()
    assert(kind == "value" and received == 1)
    assert(receiver:tryreceive() == "empty")
    began:close()
    started:close()
    sender:close()
    receiver:close()
    arena:close()
end
print("channels-ok")
-- Given seeds, the stress cases run after these (stressapp).
if ((_G as any).arg as {string})[1] ~= nil then
    require("nupp.internal.stressapp")
end
]],
        ["src/nupp/internal/stressjobs.nupp"] = STRESS_JOBS,
        ["src/nupp/internal/stressapp.nupp"] = STRESS_APP,
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the channel binary builds: " .. built)
    local output, ranOk = run(dir, EXECUTABLE)
    assert(ranOk and output == "channels-ok\n", "channel waits cooperate and cancel: " .. output)
    output, ranOk = run(dir, EXECUTABLE .. " 1 4")
    -- A minor collection may land inside collects(), so its values are free.
    assert(ranOk and CHANNELSCHANNELPATTERN:test(output), "the stress cases hold unstressed: " .. output)
    stressRuns(dir)
    os.execute("rm -rf '" .. dir .. "'")
end

return M
