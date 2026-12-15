local assert2 = require("assert")

local window = require("io.window")
local deterministic = require("nupp.window.deterministic")
local registry = require("nupp.window.registry")
local lanes = require("nupp.runtime.workerlanes")
local tasks = require("coroutine")

local M = {}

local function rejects(body, message)
    local ok, problem = pcall(body)
    assert2(not ok, "expected rejection containing " .. message)
    assert2(tostring(problem):find(message, 1, true), tostring(problem))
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
    rejects(function()
        window.open({})
    end, "no window provider can present")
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
    assert2(seen[1] < seen[2] and seen[2] < seen[3], "the other task ran while a frame waited: " .. table.concat(seen, ","))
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
    assert2(not ok and tostring(problem):find("main thread", 1, true), tostring(problem))
end

return M
