-- Worker threads in the core's C bridge (native/corebridge/worker.h): a
-- stamped binary starts instances of itself on threads of their own, each
-- with its own heap, and reads back the replies they leave. A program that
-- carries the worker entry (nupp.runtime.workerentry) runs it in a worker in
-- place of its own entry module; one that does not, as the first case's, runs
-- its entry module again, which tells the two apart by whether it has a
-- request.
local fixture = require("helpers.bundlefixture")
local NUPP = fixture.NUPP
local tempProject = fixture.tempProject
local run = fixture.run
local EXECUTABLE = fixture.EXECUTABLE

local M = {}

local PROGRAM = [[
cdef function nupp_worker_start(request: string, bytes: uint64): int64
cdef function nupp_worker_status(id: uint64): int64
cdef function nupp_worker_join(id: uint64): int64
cdef function nupp_worker_reply_bytes(id: uint64): int64
cdef function nupp_worker_reply_copy(id: uint64, exclusive buffer: voidptr, room: uint64): int64
cdef function nupp_worker_release(id: uint64): int64
cdef function nupp_worker_request_bytes(): int64
cdef function nupp_worker_set_reply(reply: string, bytes: uint64): int64
cdef function malloc(bytes: uint64): voidptr
cdef function free(takes block: voidptr)
cdef function memcmp(left: string, borrows right: voidptr, bytes: uint64): int32

local function work(n: integer): integer
    local parts: {string} = {}
    for i = 1, n * 1000 do
        parts[#parts + 1] = tostring(i)
    end
    return #table.concat(parts)
end

local function answer(n: integer): string
    return ("len=%d work=%d"):format(n, work(n))
end

local requested = nupp_worker_request_bytes()
if requested >= 0 then
    local reply = answer(requested)
    assert(nupp_worker_set_reply(reply, #reply) == 0)
    return
end

local ids: {integer} = {}
for count = 1, 6 do
    local request = string.rep("x", count * 3)
    local id = nupp_worker_start(request, #request)
    assert(id > 0, "start " .. tostring(id))
    ids[#ids + 1] = id
end
for index, id in ipairs(ids) do
    assert(nupp_worker_join(id) == 0, "worker failed")
    local expected = answer(index * 3)
    local bytes = nupp_worker_reply_bytes(id)
    assert(bytes == #expected, "reply size " .. tostring(bytes))
    local buffer = malloc(bytes)
    assert(nupp_worker_reply_copy(id, buffer, bytes) == bytes)
    assert(memcmp(expected, buffer, bytes) == 0, "reply bytes")
    free(buffer)
    assert(nupp_worker_release(id) == 0)
end
print("workers ok", #ids)
]]

function M.aStampedBinaryRunsInstancesOfItselfOnWorkerThreads()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"main"}, outDir = "build",
}}}}
]],
        ["src/main.nupp"] = PROGRAM,
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the worker binary builds: " .. built)
    for _ = 1, 3 do
        local output, ranOk = run(dir, EXECUTABLE)
        assert(ranOk and output == "workers ok\t6\n", "every worker replies: " .. output)
    end
    require("helpers.scratchdir").remove(dir)
end

-- The worker entry: each worker calls the module member its request names
-- with copied arguments, in a fresh instance whose module state is its own,
-- and the parent reads back copied results or the failure the call raised.
local JOBS = [==[
module nupp.internal.workerjobs

local calls: integer = 0

export function square(n: integer): integer
    calls += 1
    return n * n
end

export function calls_seen(): integer
    calls += 1
    return calls
end

export function describe(name: string, items: {integer}, extra: {[string]: any}): (string, integer, {[string]: any})
    local total: integer = 0
    for _, value in ipairs(items) do
        total += value
    end

    return name:upper(), total, {name = name, count = #items, nested = {flag = extra.flag, label = extra.label}}
end

export function offset(base: integer, value: integer): integer
    return base + value
end

export function nothing(): nil
    return nil
end

export function echo(bytes: string): (string, integer)
    return bytes, #bytes
end

export function fail(why: string): nil
    error("deliberate worker failure: " .. why)
end

export function unsendable(): any
    return function(): integer
        return calls
    end
end
]==]

local APP = [==[
module nupp.internal.workerapp

local lanes = require("nupp.runtime.workerlanes")
local jobs = require("nupp.internal.workerjobs")

local JOBS = "nupp.internal.workerjobs"

local function started(member: string, ...: any): integer
    local packed = table.pack(...)
    return lanes.start(lanes.request(JOBS, member, {values = packed as {any}, count = packed.n as integer}))
end

local square = started("square", 7)
local described = started("describe", "lane", {1, 2, 3, 4}, {flag = true, label = "x\0y"})
local offset = started("offset", 40, 2)
local fresh = started("calls_seen")
local empty = started("nothing")
local failed = started("fail", "on purpose")
local missing = started("absent")
local refused = started("unsendable")
local everybyte: {string} = {}
for code = 0, 255 do
    everybyte[#everybyte + 1] = string.char(code)
end
local sent = "\0\0\1\1\2" .. table.concat(everybyte) .. "\1\0"
local echoed = started("echo", sent)

local result = lanes.finish(square)
print("square", result.ok, result.values.count, result.values.values[1])
result = lanes.finish(described)
local summary = result.values.values[3] as {[string]: any}
local nested = summary.nested as {[string]: any}
print(
    "describe",
    result.ok,
    result.values.values[1],
    result.values.values[2],
    summary.name,
    summary.count,
    nested.flag,
    nested.label == "x\0y"
)
result = lanes.finish(offset)
print("offset", result.ok, result.values.values[1])
jobs.calls_seen()
result = lanes.finish(fresh)
print("fresh", result.ok, result.values.values[1])
result = lanes.finish(empty)
print("nothing", result.ok, result.values.count, result.values.values[1])
result = lanes.finish(failed)
local failure = result.failure as string
print(
    "fail",
    result.ok,
    failure:find("deliberate worker failure: on purpose", 1, true) ~= nil,
    failure:find("stack traceback:", 1, true) ~= nil,
    failure:find("[nupp-worker]", 1, true) ~= nil
)
result = lanes.finish(missing)
print("missing", result.ok, (result.failure as string):find("has no function absent", 1, true) ~= nil)
result = lanes.finish(refused)
print("refused", result.ok, (result.failure as string):find("cannot copy worker results", 1, true) ~= nil)
result = lanes.finish(echoed)
print("echo", result.ok, result.values.values[1] == sent, result.values.values[2])
local copied, why = pcall(lanes.request, JOBS, "square", {values = {function(): nil end}, count = 1})
print("request", copied, tostring(why):find("cannot copy task arguments", 1, true) ~= nil)
]==]

local EXPECTED = table.concat(
    {
        "square\ttrue\t1\t49",
        "describe\ttrue\tLANE\t10\tlane\t4\ttrue\ttrue",
        "offset\ttrue\t42",
        "fresh\ttrue\t1",
        "nothing\ttrue\t1\tnil",
        "fail\tfalse\ttrue\ttrue\ttrue",
        "missing\tfalse\ttrue",
        "refused\tfalse\ttrue",
        "echo\ttrue\ttrue\t263",
        "request\tfalse\ttrue",
        "",
    },
    "\n"
)

function M.aStampedBinaryRunsModuleMembersOnWorkersInPlaceOfItsEntry()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"nupp.internal.workerapp"}, outDir = "build",
}}}}
]],
        ["src/nupp/internal/workerjobs.nupp"] = JOBS,
        ["src/nupp/internal/workerapp.nupp"] = APP,
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the worker entry binary builds: " .. built)
    for _ = 1, 3 do
        local output, ranOk = run(dir, EXECUTABLE)
        assert(ranOk and output == EXPECTED, "every worker runs its member: " .. output)
    end
    require("helpers.scratchdir").remove(dir)
end

-- A closure literal written where a sendable function is taken is outlined
-- into a member of its module that takes what it captured first
-- (nupp.compiler.vm.sendableoutline), so a worker runs it with copies of its
-- captures: scalars, strings and tables. One capturing a value that cannot
-- be copied is refused as its request is built, in the parent.
local CLOSURES = [==[
module closures

const tasks = require("coroutine")

export function run(
    base: integer,
    label: string,
    items: {integer},
    nested: {[string]: any}
): (integer, string, integer, string)
    do local scope = tasks.scope() ;
        const scalar = scope:work(2, |value: integer| -> base + value)
        const text = scope:work(|| -> label .. "!")
        const counted = scope:work(|| -> #items + items[1])
        const deep = scope:work("?", function(suffix: string): string
            return (nested.name as string) .. ":" .. tostring((nested.inner as {[string]: any}).flag) .. suffix
        end)
        return scalar:await(), text:await(), counted:await(), deep:await()
    end
end

export function refused(): (boolean, string)
    local held: {[string]: any} = {callback = function(): nil end}
    do local scope = tasks.scope() ;
        local ok, problem = pcall(function(): nil
            scope:work(|| -> held.callback ~= nil)
        end)
        return ok, tostring(problem)
    end
end
]==]

local CLOSURES_MAIN = [==[
const closures = require("closures")

local scalar, text, counted, deep = closures.run(40, "lane", {3, 5, 7}, {name = "x", inner = {flag = true}})
print(scalar, text, counted, deep)
local ok, problem = closures.refused()
print(ok, problem:find("cannot copy task captures", 1, true) ~= nil)
]==]

function M.aStampedBinaryRunsCapturingClosuresOnWorkers()
    local dir = tempProject({
        [
            "nupp.lua"
        ] = [[
return {include = {"src"}, build = {default = "app", targets = {app = {
    kind = "binary", stub = "nupp", entries = {"main"}, outDir = "build",
}}}}
]],
        ["src/closures.nupp"] = CLOSURES,
        ["src/main.nupp"] = CLOSURES_MAIN,
    })
    local built, builtOk = run(dir, "'" .. NUPP .. "' build")
    assert(builtOk, "the closure binary builds: " .. built)
    local output, ranOk = run(dir, EXECUTABLE)
    assert(
        ranOk and output == "42\tlane!\t6\tx:true?\nfalse\ttrue\n",
        "captured closures run on workers and an uncopyable capture is refused: " .. output
    )
    require("helpers.scratchdir").remove(dir)
end

return M
