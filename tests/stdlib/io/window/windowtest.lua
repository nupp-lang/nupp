local assert2 = require("assert")

local window = require("io.window")
local deterministic = require("nupp.window.deterministic")
local registry = require("nupp.window.registry")
local lanes = require("nupp.runtime.workerlanes")
local tasks = require("coroutine")
local surfaces = require("nupp.window.surfaces")
local nativesource = require("nupp.window.nativesource")
local json = require("nupp.codec.json.provider")

local M = {}

local function rejects(body, message)
    local ok, problem = pcall(body)
    assert2(not ok, "expected rejection containing " .. message)
    assert2(tostring(problem):has(message), tostring(problem))
end

function M.framesRunAndEndWhenThePlatformClosesTheWindow()
    local display = deterministic.create()
    local installation = registry.register(display)
    local win = window.open({width = 100, height = 50})
    display:frame(0.5)
    display:frame(0.25)
    display:frame(0.125)
    local seen = {}
    for delta in win:frames() do
        seen[#seen + 1] = delta
        if #seen == 2 then
            display:requestClose()
        end
    end
    assert2(#seen == 2 and seen[1] == 0 and seen[2] == 0.25, "the first frame is handed zero, the next its own delta")
    assert2(win.closed)
    assert2(win:nextFrame() == nil, "a closed window answers nil again")
    installation:close()
end

function M.sizeAndScaleChangesRaiseTheRevisionBetweenFrames()
    local display = deterministic.create(true, 2.0)
    local installation = registry.register(display)
    local win = window.open({width = 100, height = 50})
    assert2(win.revision == 1 and win.scale == 2.0)
    assert2(win.width == 100 and win.height == 50)
    assert2(win.pixelWidth == 200 and win.pixelHeight == 100)
    display:frame(1)
    display:frame(1)
    display:frame(1)
    display:frame(1)
    local frame = 0
    for _ in win:frames() do
        frame = frame + 1
        if frame == 1 then
            assert2(win.revision == 1)
            display:resize(300, 150, 3.0)
            assert2(win.revision == 1 and win.pixelWidth == 200, "a change shows on the next frame, not this one")
        elseif frame == 2 then
            assert2(win.revision == 2 and win.pixelWidth == 300 and win.pixelHeight == 150)
            assert2(win.scale == 3.0 and win.width == 100 and win.height == 50)
            display:resize(300, 150, 3.0)
        elseif frame == 3 then
            assert2(win.revision == 2, "the same size and scale again is no change")
            display:requestClose()
        end
    end
    assert2(frame == 3)
    installation:close()
end

function M.openRaisesWhenNoProviderCanPresent()
    local display = deterministic.create(false)
    local installation = registry.register(display)
    rejects(
        function()
            window.open({})
        end,
        "no window provider can present"
    )
    installation:close()
end

-- What a `do` block with `local scope = coroutine.scope()` lowers to: the body
-- runs with the scope, and the scope settles on every exit.
local function scoped(body)
    local scope = tasks.scope()
    local ok, problem = pcall(body, scope)
    local settled, settleProblem = pcall(scope.close, scope)
    if not ok then
        error(problem, 0)
    end
    if not settled then
        error(settleProblem, 0)
    end
end

function M.anotherTaskRunsBetweenFramesAndWhileTheFrameWaits()
    local display = deterministic.create()
    local installation = registry.register(display)
    local win = window.open({})
    local counted, seen = 0, {}
    scoped(function(scope)
        local finished = false
        scope:spawn(function()
            while not finished do
                counted = counted + 1
                tasks.checkpoint()
            end
        end)
        -- The driver's own task: a pass every few turns of the other one.
        scope:spawn(function()
            local last = -1
            while not finished do
                if counted >= last + 3 then
                    last = counted
                    display:pass(0.1)
                end
                tasks.checkpoint()
            end
        end)
        scope:spawn(function()
            for _ in win:frames() do
                seen[#seen + 1] = counted
                if #seen == 3 then
                    display:requestClose()
                end
            end
            finished = true
        end)
    end)
    installation:close()
    assert2(#seen == 3)
    assert2(
        seen[1] < seen[2] and seen[2] < seen[3],
        "the other task ran while a frame waited: " .. table.concat(seen, ",")
    )
end

function M.aParkedFrameBodyKeepsItsSnapshotAndTheNextFrameIsHandedZero()
    local display = deterministic.create()
    local installation = registry.register(display)
    local win = window.open({width = 100, height = 50})
    local deltas, revisions, inside = {}, {}, {}
    scoped(function(scope)
        local finished = false
        -- The driver's own task: one pass per turn, whatever the program is doing.
        scope:spawn(function()
            while not finished do
                display:pass(0.5)
                tasks.checkpoint()
            end
        end)
        scope:spawn(function()
            for delta in win:frames() do
                deltas[#deltas + 1] = delta
                revisions[#revisions + 1] = win.revision
                if #deltas == 1 then
                    display:resize(300, 150, 1.0)
                    for _ = 1, 4 do
                        tasks.checkpoint() -- the body parks: the driver keeps passing
                    end
                    inside = {win.revision, win.pixelWidth}
                elseif #deltas == 3 then
                    display:requestClose()
                end
            end
            finished = true
        end)
    end)
    installation:close()
    assert2(inside[1] == 1 and inside[2] == 100, "a change that arrives while the body is parked is not shown to it")
    assert2(#deltas == 3, "frames: " .. #deltas)
    assert2(deltas[1] == 0, "the first frame is handed zero")
    assert2(deltas[2] == 0, "the frame after a parked body is handed zero, not the time spent parked")
    assert2(deltas[3] > 0, "a frame that did not park is handed its delta")
    assert2(revisions[1] == 1 and revisions[2] == 2, "the change shows on the next frame")
end

function M.openFromAWorkerRaises()
    local display = deterministic.create()
    local installation = registry.register(display)
    local inworker = lanes.inworker
    lanes.inworker = function()
        return true
    end
    local ok, problem = pcall(window.open, {})
    lanes.inworker = inworker
    installation:close()
    assert2(not ok and tostring(problem):has("main thread"), tostring(problem))
end

local function source(platform)
    return surfaces.Source(platform, 1, 2, 3, "test")
end

function M.aSourceIsRegisteredLeasedAndReleasedWithEveryRetainPaired()
    local destroyed = {}
    local registration = surfaces.register(source(surfaces.XLIB), {
        destroyView = function()
            destroyed[#destroyed + 1] = "view"
        end,
        destroyWindow = function()
            destroyed[#destroyed + 1] = "window"
        end,
    })
    local lease = surfaces.acquire()
    assert2(lease ~= nil and lease.source.platform == surfaces.XLIB and lease.source.window == 3)
    assert2(surfaces.acquire() == nil, "a second lease is refused while the first is held")
    lease:close()
    local again = surfaces.acquire()
    assert2(again ~= nil, "a released source can be leased again")
    again:close()
    assert2(#destroyed == 0, "nothing is destroyed while the window is registered")
    registration:unregister()
    local retains, releases = surfaces.counts(registration)
    assert2(retains == 3 and releases == 3, retains .. " retains, " .. releases .. " releases")
    assert2(destroyed[1] == "view" and destroyed[2] == "window" and #destroyed == 2)
    assert2(surfaces.acquire() == nil, "an unregistered source is not leased")
end

function M.registrationRejectsAnUnknownPlatformAndASecondSource()
    local noop = {
        destroyWindow = function()
        end
    }
    rejects(
        function()
            surfaces.register(source(99), noop)
        end,
        "unknown platform tag"
    )
    local registration = surfaces.register(source(surfaces.WAYLAND), noop)
    rejects(
        function()
            surfaces.register(source(surfaces.METAL), noop)
        end,
        "already registered"
    )
    registration:unregister()
end

function M.closingTheWindowWithTheLeaseHeldDefersDestructionUntilTheLeaseIsReleased()
    local display = deterministic.create(true, 1.0, surfaces.METAL)
    local installation = registry.register(display)
    local win = window.open({})
    local lease = surfaces.acquire()
    assert2(lease ~= nil)
    window.close(win)
    assert2(win.closed)
    assert2(surfaces.acquire() == nil, "close makes the source unavailable to new leases")
    assert2(#display.display.destroyed == 0, "the lease still holds the handles")
    lease:close()
    local destroyed = display.display.destroyed
    assert2(#destroyed == 2 and destroyed[1] == "view" and destroyed[2] == "window", table.concat(destroyed, ","))
    installation:close()
end

function M.closingTheWindowWithNoLeaseDestroysTheViewThenTheWindow()
    local display = deterministic.create(true, 1.0, surfaces.WIN32)
    local installation = registry.register(display)
    local win = window.open({})
    window.close(win)
    local destroyed = display.display.destroyed
    assert2(#destroyed == 2 and destroyed[1] == "view" and destroyed[2] == "window")
    assert2(surfaces.acquire() == nil)
    installation:close()
end

-- The probe is the one process this suite starts: the question is what a C
-- compiler says about native/include/nuppsurfacesource.h. NUPP_SURFACESOURCE_ABI
-- names output already printed from it, and without that or a C compiler
-- (NUPP_CC, cc or gcc) the case is skipped; NUPP_REQUIRE_SURFACESOURCE makes
-- that a failure.
local function probeOutput()
    local path = os.getenv("NUPP_SURFACESOURCE_ABI")
    if path ~= nil and path ~= "" then
        local file = assert(io.open(path, "rb"))
        local text = file:read("*a")
        file:close()
        return text
    end
    -- The shell quoting below is POSIX; where it is not, only a named output counts.
    if package.config:sub(1, 1) == "\\" then
        return nil
    end
    local binary = os.tmpname()
    for _, compiler in ipairs({os.getenv("NUPP_CC") or "cc", "gcc"}) do
        local built = os.execute(
            (
                "%s -std=c11 -Inative/include tests/fixtures/window/surfacesource.c -o '%s' 2>/dev/null"
            ):format(compiler, binary)
        )
        if built == 0 or built == true then
            local pipe = assert(io.popen("'" .. binary .. "'"))
            local text = pipe:read("*a")
            pipe:close()
            os.remove(binary)
            assert2(text ~= "", "the layout probe printed nothing")
            return text
        end
    end
    os.remove(binary)

    return nil
end

function M.theNativeSurfaceSourceLayoutMatchesItsHeader()
    local text = probeOutput()
    if text == nil then
        local required = os.getenv("NUPP_REQUIRE_SURFACESOURCE")
        assert2(
            required == nil or required == "",
            "NUPP_REQUIRE_SURFACESOURCE is set and no probe output or C compiler is available"
        )
        assert2.suite.skip("no header layout probe output and no C compiler")
    end
    local expected = assert(json.decode(text))
    local wanted = expected.NativeSurfaceSourceV1
    local actual = nativesource.layoutinfo().NativeSurfaceSourceV1
    assert2(actual.size == wanted.size and actual.alignment == wanted.alignment, "size or alignment differs")
    local count = 0
    for field, offset in pairs(wanted.fields) do
        assert2(actual.fields[field] == offset, "field differs: " .. field)
        count = count + 1
    end
    assert2(count == 9)
end

return M
