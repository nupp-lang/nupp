-- Worker threads in the core's C bridge (native/corebridge/worker.h): a
-- stamped binary starts instances of itself on threads of their own, each
-- with its own heap, and reads back the replies they leave. Until the worker
-- entry lands, a worker instance runs the program's entry module again, which
-- tells the two apart by whether it has a request.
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
        ["nupp.lua"] = [[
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
    os.execute("rm -rf '" .. dir .. "'")
end

return M
