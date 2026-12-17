-- The windowless pump of the SDL runtime module, against a live SDL3 library:
-- the events subsystem with no video, a user event pushed into the queue, and
-- the tasks that share the main thread's scheduler. Without the library the
-- cases are skipped, and NUPP_REQUIRE_SDL3 makes that a failure.
local assertions = require("assert")
local sdl = require("nupp.runtime.provider.sdl")
local sdlruntime = require("nupp.runtime.provider.sdlruntime")
local tasks = require("coroutine")

local M = {}

local function set(name)
    local value = os.getenv(name)
    return value ~= nil and value ~= ""
end

local function live()
    if not set("NUPP_SDL3_LIBRARY") then
        assert(not set("NUPP_REQUIRE_SDL3"), "NUPP_REQUIRE_SDL3 is set and NUPP_SDL3_LIBRARY is not")
        assertions.suite.skip("NUPP_SDL3_LIBRARY names no SDL3 library")
    end
end

-- Lets the other tasks on this thread run until `done` holds, and fails when
-- it does not within ten seconds.
local function until_(done, what)
    local deadline = os.monotonic() + 10000
    while not done() do
        assert(os.monotonic() < deadline, "timed out waiting for " .. what)
        tasks.sleep(1)
    end
end

-- Holds the events subsystem for the extent of `body`.
local function withEvents(body)
    sdlruntime.acquire(sdl.INIT_EVENTS)
    local ok, problem = pcall(body)
    sdlruntime.release(sdl.INIT_EVENTS)
    if not ok then
        error(problem, 0)
    end
end

-- base-passes: the Test strength job has no SDL3 library, so it skips; the SDL3 jobs run it live
function M.theWindowlessPumpDrainsAPushedEventWhileAnotherTaskRuns()
    live()
    withEvents(function()
        local kind = sdl.registerevents(1)
        local seen = {}
        local unroute = sdlruntime.route(kind, kind, function(event)
            seen[#seen + 1] = sdl.usercode(event)
        end)
        local attachment = sdlruntime.attach()
        local counted = 0
        local scope = tasks.scope()
        local finished = false
        scope:spawn(function()
            while not finished do
                counted = counted + 1
                tasks.sleep(1)
            end
        end)
        sdl.pushevent(sdl.userevent(kind, 42))
        until_(function()
            return #seen == 1
        end, "the pump to drain the event")
        assert(seen[1] == 42)
        -- The pump keeps draining, and the other task keeps running between drains.
        local drained, countedBefore = sdlruntime.windowlessdrained(), counted
        until_(function()
            return sdlruntime.windowlessdrained() >= drained + 3
        end, "three more drains")
        assert(counted > countedBefore, "another task ran while the pump waited")
        finished = true
        scope:close()
        attachment:detach()
        unroute()
        assert(sdlruntime.windowlessowner() == nil)
    end)
end

-- base-passes: the Test strength job has no SDL3 library, so it skips; the SDL3 jobs run it live
function M.aSourceThatRaisesInTheWindowlessPumpLeavesItRunning()
    live()
    withEvents(function()
        local kind = sdl.registerevents(1)
        local seen = {}
        local unroute = sdlruntime.route(kind, kind, function(event)
            local code = sdl.usercode(event)
            if code == 1 then
                error("the source failed", 0)
            end
            seen[#seen + 1] = code
        end)
        local attachment = sdlruntime.attach()
        sdl.pushevent(sdl.userevent(kind, 1))
        sdl.pushevent(sdl.userevent(kind, 2))
        until_(function()
            return #seen == 1
        end, "the pump to drain the event after the one that raised")
        assert(seen[1] == 2)
        sdl.pushevent(sdl.userevent(kind, 3))
        until_(function()
            return #seen == 2
        end, "the pump to drain a later event")
        attachment:detach()
        unroute()
    end)
end

-- base-passes: the Test strength job has no SDL3 library, so it skips; the SDL3 jobs run it live
function M.thePumpStopsWhenTheLastSubsystemIsReleased()
    live()
    sdlruntime.acquire(sdl.INIT_EVENTS)
    local attachment = sdlruntime.attach()
    assert(sdlruntime.windowlessowner() == attachment.id, "a held subsystem and an open handle start the pump")
    sdlruntime.release(sdl.INIT_EVENTS)
    assert(sdlruntime.windowlessowner() == nil, "releasing the last subsystem stops the pump")
    sdlruntime.acquire(sdl.INIT_EVENTS)
    assert(sdlruntime.windowlessowner() == attachment.id, "holding a subsystem again starts it again")
    attachment:detach()
    assert(sdlruntime.windowlessowner() == nil, "closing the owner of the last handle stops the pump")
    sdlruntime.release(sdl.INIT_EVENTS)
end

-- base-passes: the Test strength job has no SDL3 library, so it skips; the SDL3 jobs run it live
function M.thePumpMovesToTheNextOldestHandleWhenItsOwnerCloses()
    live()
    withEvents(function()
        local first = sdlruntime.attach()
        local second = sdlruntime.attach()
        local third = sdlruntime.attach()
        assert(sdlruntime.windowlessowner() == first.id, "the oldest handle runs the pump")
        second:detach()
        assert(sdlruntime.windowlessowner() == first.id, "closing another handle changes nothing")
        first:detach()
        assert(sdlruntime.windowlessowner() == third.id, "the next oldest runs it in the same turn")
        third:detach()
        assert(sdlruntime.windowlessowner() == nil)
    end)
end

-- base-passes: the Test strength job has no SDL3 library, so it skips; the SDL3 jobs run it live
function M.aFrameLoopThatPumpsStopsTheWindowlessPumpAndItStartsAgainWhenNoneDoes()
    live()
    withEvents(function()
        local attachment = sdlruntime.attach()
        until_(function()
            return sdlruntime.windowlessdrained() > 0
        end, "the pump to drain with no frame loop")
        -- A frame loop: it pumps more often than the interval.
        local settled = sdlruntime.windowlessdrained()
        local loopEnds = os.monotonic() + 20 * sdlruntime.PUMP_INTERVAL_MS
        while os.monotonic() < loopEnds do
            sdlruntime.pump()
            tasks.sleep(1)
        end
        assert(sdlruntime.windowlessdrained() <= settled + 1, "the windowless pump drained while a frame loop pumped")
        -- The loop stops pumping.
        local stopped = sdlruntime.windowlessdrained()
        until_(function()
            return sdlruntime.windowlessdrained() > stopped
        end, "the windowless pump to start again")
        attachment:detach()
    end)
end

return M
