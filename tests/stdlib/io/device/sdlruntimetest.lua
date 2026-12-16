-- The SDL runtime module: routing, the lifecycle keeper, and, where
-- NUPP_SDL3_LIBRARY names SDL3, a pump of the events subsystem with no video.
-- Without the library the live case is skipped, and NUPP_REQUIRE_SDL3 makes
-- that a failure.
local assertions = require("assert")
local sdl = require("nupp.runtime.provider.sdl")
local sdlruntime = require("nupp.runtime.provider.sdlruntime")

local M = {}

local function rejects(body, message)
    local ok, problem = pcall(body)
    assert(not ok, "expected rejection containing " .. message)
    assert(tostring(problem):find(message, 1, true), tostring(problem))
end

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

local function event(kind)
    return sdl.newevent(kind)
end

local function nothing()
end

function M.anEventGoesToTheSourceWhoseRangeHoldsItsType()
    local seen = {}
    local unroute = sdlruntime.route(0x9000, 0x9001, function(value)
        seen[#seen + 1] = sdl.eventtype(value)
    end)
    assert(sdlruntime.dispatch(event(0x9001)))
    assert(not sdlruntime.dispatch(event(0x9002)))
    unroute()
    assert(not sdlruntime.dispatch(event(0x9000)))
    assert(#seen == 1 and seen[1] == 0x9001)
end

function M.overlappingAndEmptyRoutesAreRefused()
    local unroute = sdlruntime.route(0x9100, 0x9110, nothing)
    rejects(
        function()
            sdlruntime.route(0x9110, 0x9120, nothing)
        end,
        "overlaps"
    )
    rejects(
        function()
            sdlruntime.route(0x9200, 0x91ff, nothing)
        end,
        "is empty"
    )
    unroute()
    sdlruntime.route(0x9110, 0x9120, nothing)()
end

function M.aSubsystemThatIsNotHeldCannotBeReleased()
    rejects(
        function()
            sdlruntime.release(sdl.INIT_GAMEPAD)
        end,
        "is not held"
    )
end

-- The keeper only sets a flag; the state changes at the next drain, and an
-- event that is not a lifecycle one sets nothing.
function M.theDriverReadsASetLifecycleFlagAtItsNextDrain()
    sdlruntime.keep(event(sdl.EVENT_QUIT))
    sdlruntime.pump()
    local before = sdlruntime.lifecycle()
    assert(not before.lowMemory and not before.terminating and not before.willEnterBackground)
    sdlruntime.keep(event(sdl.EVENT_LOW_MEMORY))
    assert(not sdlruntime.lifecycle().lowMemory)
    sdlruntime.pump()
    local after = sdlruntime.lifecycle()
    assert(after.lowMemory and not after.terminating and not after.willEnterBackground)
    sdlruntime.keep(event(sdl.EVENT_WILL_ENTER_BACKGROUND))
    sdlruntime.pump()
    local last = sdlruntime.lifecycle()
    assert(last.willEnterBackground and last.lowMemory and not last.terminating)
end

-- The events subsystem starts with no video, a pushed event is pumped and
-- routed to its source, and a pushed lifecycle event reaches the keeper SDL3
-- runs as its event watch.
function M.theEventsSubsystemPumpsAndRoutesAPushedEvent()
    live()
    sdlruntime.acquire(sdl.INIT_EVENTS)
    assert(sdl.isopen())
    assert(sdl.wasinit(sdl.INIT_EVENTS) ~= 0)
    assert(sdl.wasinit(sdl.INIT_VIDEO) == 0)
    local kind = sdl.registerevents(1)
    local codes = {}
    local unroute = sdlruntime.route(kind, kind, function(value)
        codes[#codes + 1] = sdl.usercode(value)
    end)
    sdl.pushevent(sdl.userevent(kind, 7))
    assert(#codes == 0)
    assert(sdlruntime.pump() >= 1)
    assert(#codes == 1 and codes[1] == 7, "the pushed event was not routed")
    assert(not sdlruntime.lifecycle().terminating)
    sdl.pushevent(event(sdl.EVENT_TERMINATING))
    sdlruntime.pump()
    assert(sdlruntime.lifecycle().terminating, "the event watch did not set the flag")
    unroute()
    -- A second holder keeps the subsystem running past the first release.
    sdlruntime.acquire(sdl.INIT_EVENTS)
    assert(sdlruntime.holds(sdl.INIT_EVENTS) == 2)
    sdlruntime.release(sdl.INIT_EVENTS)
    assert(sdl.wasinit(sdl.INIT_EVENTS) ~= 0, "the first release stopped a held subsystem")
    sdlruntime.release(sdl.INIT_EVENTS)
    assert(sdlruntime.holds(sdl.INIT_EVENTS) == 0)
    assert(sdl.wasinit(sdl.INIT_EVENTS) == 0, "the last release left the subsystem running")
end

return M
