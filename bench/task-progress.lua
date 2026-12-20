-- Native task progress overhead, excluding compiler startup.
-- Run with ./bin/nupp run bench/task-progress.lua [control]
-- Pass control when running with a compiler that predates progress inspection.

require("nupp.runtime.standardcoroutine")
require("nupp.runtime.standardos")
local tasks = require("coroutine")
local iterations = tonumber(os.getenv("NUPP_TASK_PROGRESS_ITERATIONS")) or 20000
local warmup = math.max(1, math.floor(iterations / 10))

local function empty()
end

local function disabled(count)
    local scope = tasks.scope()
    for _ = 1, count do
        scope:spawn(empty):await()
    end
    scope:close()
end

local function checkpoints(count)
    local scope = tasks.scope()
    scope:spawn(function()
        for _ = 1, count do
            tasks.checkpoint()
        end
    end):await()
    scope:close()
end

local function reports(count)
    local scope = tasks.scope()
    local child = scope:spawn(function()
        tasks.report("measure", 0, count, "operations")
        for index = 1, count do
            tasks.report(nil, index)
        end
    end)
    child:await()
    assert(child:inspect().report.completed == count)
    scope:close()
end

local function snapshots(count)
    local scope = tasks.scope(nil, nil, true)
    local child = scope:spawn(empty)
    local latest
    for _ = 1, count do
        latest = child:inspect()
    end
    assert(latest.status == "queued" and latest.id == child:inspect().id)
    scope:close()
end

local function measure(name, run)
    run(warmup)
    local started = os.monotonic()
    run(iterations)
    local elapsed = os.monotonic() - started
    print(string.format("%s\t%d\t%.3f\t%.3f", name, iterations, elapsed, elapsed * 1000 / iterations))
end

print("case\toperations\tmilliseconds\tmicroseconds_per_operation")
measure("inspection disabled", disabled)
measure("plain checkpoints", checkpoints)
if arg[1] ~= "control" then
    measure("frequent reports", reports)
    measure("snapshot reads", snapshots)
end
