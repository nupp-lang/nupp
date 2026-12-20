-- One native-core workload per invocation. The driver interleaves fresh processes.
local bytes = require("bytes")
local streams = require("io")
local path, route, file, port, chunk, rounds, expectedDigest = table.unpack(arg)
port, chunk, rounds = tonumber(port), tonumber(chunk), tonumber(rounds)

local dataFile = assert(io.open(file, "rb"))
local expected = dataFile:read("*a")
dataFile:close()
local destination
local format, compressed
if path == "compression" then
    format = bytes.compress("gzip")
    local fixture = assert(io.open(file .. ".gz", "rb"))
    compressed = fixture:read("*a")
    fixture:close()
end

local function closer(resource, view)
    return function()
        if view then
            view:close()
        end
        resource:close()
    end
end

local function openReader()
    if path == "file" then
        local input = assert(io.open(file, "rb"))
        local view = input:reader()
        return view, closer(input, view)
    elseif path == "process" then
        local child = assert(streams.popen({"/bin/cat", file}, {stdin = "null", stdout = "pipe", stderr = "null"}))
        return child.stdout, function()
            assert(child:wait().exitcode == 0)
            child:_drop()
        end
    elseif path == "network" then
        local connection = assert(require("io.net").connect({host = "127.0.0.1", port = port}))
        return connection, closer(connection)
    elseif path == "http" then
        local client = require("io.http").Client.create({timeoutms = 10000})
        local url = assert(require("io.internal.uri").newuri("http://127.0.0.1:" .. port .. "/payload"))
        local response = assert(client:send({url = url}))
        return response.body, function()
            response:close()
            client:close()
        end
    elseif path == "compression" then
        local reader = format:reader(streams.Reader.of(compressed), {workspacebytes = chunk})
        return reader, closer(reader)
    end
    error("unknown workload " .. tostring(path))
end

local function littleEndian32(text, at)
    return text:byte(at) + text:byte(at + 1) * 256 + text:byte(at + 2) * 65536 + text:byte(at + 3) * 16777216
end

local function scalar()
    local reader = streams.Reader.of(expected):scalar()
    local sum = 0
    while reader:remaining() ~= 0 do
        local word
        if route == "read" then
            word = littleEndian32(reader:readbytes(4), 1)
        else
            word = reader:readuint32()
        end
        sum = sum + word
    end

    return #expected, #expected // 4, 0, sum
end

local function transfer(verify)
    local source, close = openReader()
    local total, reads, short = 0, 0, 0
    local lease, span
    if route == "span" then
        lease = destination:reserve(chunk)
        span = lease:span()
    end
    while true do
        local count
        if route == "read" then
            local part = assert(source:read(chunk))
            count = #part
            if verify then
                assert(part == expected:sub(total + 1, total + count), path .. " string differs")
            end
        elseif route == "lease" then
            count = assert(source:readinto(destination:reserve(chunk)))
            if verify then
                assert(destination:tostring() == expected:sub(total + 1, total + count), path .. " lease differs")
            end
            destination:reset()
        else
            count = assert(source:readspan(span))
            if verify then
                span:drop()
                lease:commit(count)
                assert(destination:tostring() == expected:sub(total + 1, total + count), path .. " span differs")
                destination:reset()
                lease = destination:reserve(chunk)
                span = lease:span()
            end
        end
        if count == 0 then
            break
        end
        reads = reads + 1
        if count < chunk then
            short = short + 1
        end
        total = total + count
    end
    if span then
        span:drop()
        lease:commit(0)
    end
    close()
    assert(total == #expected, path .. " returned a different byte count")

    return total, reads, short, 0
end

local quiet
if path == "pending" then
    quiet = assert(streams.popen({"/bin/cat"}, {stdin = "pipe", stdout = "pipe", stderr = "null"}))
end

local function quietPoll()
    local polls = 256
    for _ = 1, polls do
        local result, over = quiet.stdout:poll(chunk, 0)
        assert(result == nil and not over, "quiet pipe returned data or ended")
    end

    return 0, polls, 0, 0
end

local function digestInput()
    local format = bytes.digest("sha256")
    local context = format:create()
    if route == "span" then
        assert(context:writespan(require("bytes.span").fromstring(expected)) == #expected)
    else
        assert(context:write(expected))
    end

    local digest = context:hexdigest()
    assert(digest == expectedDigest, "digest differs from the reference")

    return #expected, 1, 0, digest
end

local operation = ({scalar = scalar, pending = quietPoll, digest = digestInput})[path] or transfer
if (route == "span" or route == "lease") and path ~= "scalar" and path ~= "digest" then
    destination = bytes.Buffer.create(chunk)
end
local _, _, _, referenceSum = operation(true)
if path == "scalar" then
    local expectedSum = 0
    local offset = 1
    while offset <= #expected do
        expectedSum = expectedSum + littleEndian32(expected, offset)
        offset = offset + 4
    end
    assert(referenceSum == expectedSum, "scalar sum differs")
end
collectgarbage("collect")
local before = collectgarbage("count")
local time = os.monotonic()
local total, reads, short = 0, 0, 0
local round = 0
while round < rounds do
    local count, calls, partial, sum = operation(false)
    assert(sum == referenceSum)
    total, reads, short = total + count, reads + calls, short + partial
    round = round + 1
end
local elapsed = os.monotonic() - time

-- Sample one separate operation with collection stopped. The destination
-- remains live so its reusable storage is represented in the retained result.
collectgarbage("collect")
local memoryStart = collectgarbage("count")
collectgarbage("stop")
operation(false)
local temporary = collectgarbage("count") - memoryStart
collectgarbage("restart")
collectgarbage("collect")
local retained = collectgarbage("count")
print(
    (
        "%s\t%s\t%d\t%d\t%d\t%.9f\t%.3f\t%.3f\t%.3f\t%d"
    ):format(
        path,
        route,
        total,
        reads,
        short,
        elapsed,
        temporary,
        retained,
        retained - before,
        destination and destination:capacity() or 0
    )
)
if destination then
    destination:close()
end
if quiet then
    quiet.stdin:close()
    assert(quiet:wait().exitcode == 0)
    quiet:_drop()
end
