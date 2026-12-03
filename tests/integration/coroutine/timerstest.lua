local testAssert = require("assert")
-- The one clock, and the one timer source behind every wait.
--
-- A sleep promises a lower bound. Check the order of timer callbacks directly
-- so a pause on a loaded machine cannot change the result.
local time = require("coroutine")
local suspension = require("nupp.runtime.standardcoroutine").value
local suspensionHost = require("coroutine.host")
require("nupp.runtime.standardcoroutine")
local tasks = require("coroutine")
local native = require("nupp.compiler.native")

local M = {}

function M.monotonicTimeOnlyMovesForward()
    local first = os.monotonic()
    local last = first
    for _ = 1, 200 do
        local reading = os.monotonic()
        assert(reading >= last, "monotonic time went backwards")
        last = reading
    end
    assert(last >= first, "monotonic time did not advance across the loop")
end

function M.wallTimeIsUnixMillisecondsAndNotTheMonotonicReading()
    local wall = os.walltime()
    -- Far enough past 2023 to catch a seconds-for-milliseconds mistake, and below
    -- year 5138 to catch the reverse.
    assert(wall > 1.7e12, "wall time is not Unix milliseconds: " .. tostring(wall))
    assert(wall < 1.0e14, "wall time is too large to be milliseconds: " .. tostring(wall))
    -- The monotonic origin is unspecified, so the two are only required to differ.
    -- Sharing an origin would mean `now` was the wall clock under another name.
    assert(math.abs(wall - os.monotonic()) > 1.0e9, "the two clocks share an origin")
end

function M.sleepWaitsAtLeastTheRequestedDuration()
    local started = os.monotonic()
    time.sleep(25)
    assert(os.monotonic() - started >= 25, "sleep returned early")
end

function M.fractionalSleepKeepsItsSubMillisecondPart()
    local started = os.monotonic()
    time.sleep(1.5)
    assert(os.monotonic() - started >= 1.5, "fractional sleep returned early")
end

function M.sleepingForNothingDoesNotPark()
    -- Zero is not a yield point. Under the blocking driver a park with no source
    -- registered raises, so if this parked at all it would not merely be slow.
    local started = os.monotonic()
    time.sleep(0)
    assert(os.monotonic() - started < 5, "sleeping for zero parked")
end

function M.sleepUntilTakesTheDeadlineItIsGiven()
    local started = os.monotonic()
    time.sleepuntil(started + 25)
    assert(os.monotonic() - started >= 25, "sleepUntil returned early")

    -- A deadline already past is not an error and not a park.
    local again = os.monotonic()
    time.sleepuntil(again - 1000)
    assert(os.monotonic() - again < 5, "a passed deadline still waited")
end

function M.invalidDurationsAndDeadlinesAreRefused()
    local notANumber = 0 / 0
    for _, operation in ipairs({
        {name = "sleep", call = time.sleep},
        {name = "sleepUntil", call = time.sleepuntil},
        {
            name = "wakeAt",
            call = function(deadline)
                return time.wakeat(deadline, function()
                end)
            end,
        },
    }) do
        for _, bad in ipairs({-1, -0.5, math.huge, notANumber}) do
            local ok, problem = pcall(operation.call, bad)
            testAssert.eq(ok, false, operation.name .. " accepted " .. tostring(bad))
            assert(
                tostring(problem):find("finite non-negative", 1, true) ~= nil,
                operation.name .. " did not explain its refusal: " .. tostring(problem)
            )
        end
    end
end

function M.pendingTimersFireInDeadlineOrder()
    local order = {}
    local started = os.monotonic()
    for _, delay in ipairs({60, 20, 40}) do
        time.wakeat(started + delay, function()
            order[#order + 1] = delay
        end)
    end
    time.sleepuntil(started + 60)
    suspensionHost.poll()
    testAssert.deepeq(order, {20, 40, 60}, "timers should fire in deadline order")
end

function M.anAbandonedWaitTakesItsTimerWithIt()
    local started = os.monotonic()
    local answer, which = tasks.race({
        function()
            time.sleep(2000)
            return "slow"
        end,
        function()
            time.sleep(20)
            return "fast"
        end,
    })
    testAssert.eq(answer, "fast", "the wrong branch won")
    testAssert.eq(which, 2, "the winner was reported as the wrong branch")
    assert(os.monotonic() - started < 500, "the race waited for the loser's timer")

    -- The loser's entry must be gone rather than merely ignored: a stale entry
    -- would resume a subscription nobody is waiting on when its time came.
    local again = os.monotonic()
    time.sleep(25)
    assert(os.monotonic() - again >= 25, "a later sleep was cut short by a dead timer")
end

function M.wakeAtCallbacksAndCancellationAreExactlyOnce()
    local cancelledCalls = 0
    local cancel = time.wakeat(os.monotonic(), function()
        cancelledCalls = cancelledCalls + 1
    end)
    cancel()
    cancel()
    suspensionHost.poll()
    testAssert.eq(cancelledCalls, 0, "a cancelled deadline still fired")

    local calls = 0
    local completed
    local cancelCompleted = time.wakeat(os.monotonic(), function(ok)
        calls = calls + 1
        completed = ok
    end)
    suspensionHost.poll()
    suspensionHost.poll()
    cancelCompleted()
    testAssert.eq(calls, 1, "one deadline fired more than once")
    testAssert.eq(completed, true, "the native timer did not report completion")
end

function M.independentCoroutinesDoNotInheritEachOthersTaskDeadlines()
    -- A coroutine created outside a task child is its own root frame. Leaving one
    -- parked with a scope open must not make a second coroutine inherit its deadline.
    local function withOpenScope(deadline)
        return suspension.create(function()
            local scope = tasks.scope(nil, deadline)
            coroutine.yield(tasks.deadline())
            scope:close()
        end)
    end

    local first = withOpenScope(1000)
    local second = withOpenScope(100000)
    local firstOpened, firstDeadline = coroutine.resume(first)
    local secondOpened, secondDeadline = coroutine.resume(second)
    assert(firstOpened, "the first coroutine did not open its scope")
    assert(secondOpened, "the second coroutine did not open its scope")
    assert(secondDeadline > firstDeadline + 50000, "an independent coroutine inherited another coroutine's deadline")
    assert(coroutine.resume(second), "the second coroutine did not settle its scope")
    assert(coroutine.resume(first), "the first coroutine did not settle its scope")
    testAssert.eq(tasks.deadline(), nil, "an independent scope leaked onto the main thread")
end

function M.aSleepInsideAHandlerParksRatherThanBlocking()
    -- The host contract: a handler is asked to park, drives the sources itself, and
    -- the sleeping half of the timer source is never reached.
    local parked = 0
    local handler = {
        park = function(_, waiting)
            parked = parked + 1
            while not waiting:ready() do
                suspensionHost.poll()
            end
        end,
        canpark = function()
            return true
        end,
        shutdown = function()
        end,
    }
    local started = os.monotonic()
    do
        local handling = suspensionHost.install(handler)
        time.sleep(25)
        handling:close()
    end

    testAssert.eq(parked, 1, "the sleep did not reach the installed handler")
    assert(os.monotonic() - started >= 25, "the parked sleep returned early")
end

function M.timeSelectsTheRustBaseProvider()
    local feature = assert(native.feature("native.time"))
    testAssert.eq(feature.provider, "nupp_native", "time provider")
    testAssert.eq(feature.providerDriver, "native-rust", "time provider driver")
    testAssert.eq(feature.providerFeature, "base", "time provider feature")
    testAssert.eq(feature.host, "native-time", "time is linked into every native host")
    testAssert.deepeq(native.requiredHostFeatureNames({["native.time"] = true}), {"native-time"})
    local expanded = native.expand({["native.time"] = true})
    assert(expanded["runtime.native"], "time omitted the Rust ABI runtime")
end

return M
