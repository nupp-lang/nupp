-- The public HTTP state machine joined to the real native provider and a loopback
-- HTTP/1.1 peer. This covers the two suspension-driver modes in addition to the
-- provider's byte paths.
local test = require("assert")
local native = require("nupp.compiler.native")
local suspension = require("nupp.runtime.standardcoroutine").value
local suspensionHost = require("coroutine.host")
local tasks = require("coroutine")

local M = {}

local HERE = require("helpers.paths").tests

local regex = require("regex")
local UNIQUEPATTERN = regex.compile([[([A-Fa-f0-9]+)$]])
local root, http, buffers, process, files, port, server, unavailable

local function startProcess(command, options)
    return assert(process.popen(command, options))
end

local function newHttpClient(options)
    return http.Client.create(options)
end

local function temporaryRoot()
    local base = os.getenv("TMPDIR") or "/tmp"
    -- Two workers sharding this suite can start in the same clock second and
    -- draw the same seeded random suffix, so a per-process address keeps one
    -- worker's teardown out of the other's root.
    local unique = UNIQUEPATTERN:find(tostring({}))?.:get(1) or "0"
    return (
        base:cutsuffix("/")
    ) .. "/nupp-http-test-" .. tostring(os.time()) .. "-" .. unique .. "-" .. tostring(math.random(1, 1e9))
end

local function startServer()
    local portFile = root .. "/port"
    server = startProcess({"node", HERE .. "/fixtures/http_server.mjs", portFile}, {
        stdin = "null",
        stdout = "null",
        stderr = "null",
    })
    local started = os.clock()
    while os.clock() - started < 5 do
        local file = io.open(portFile, "rb")
        if file then
            local value = tonumber(file:read("*a"))
            file:close()
            if value then
                return value
            end
        end
    end

    return nil, "the loopback server did not become ready"
end

function M.beforeAll()
    math.randomseed(os.time())
    root = temporaryRoot()
    os.execute("mkdir -p '" .. root .. "'")

    process = require("io")
    http = require("io.http")
    buffers = require("io")
    files = require("io.internal.files")
    port, unavailable = startServer()
end

function M.afterAll()
    if server then
        if server:isrunning() then
            server:kill(true)
        end
        server:close()
    end
    if root then
        os.execute("chmod -R u+w '" .. root .. "' 2>/dev/null")
        os.execute("rm -rf '" .. root .. "'")
    end
end

local function ready()
    if unavailable then
        test.suite.skip("the HTTP provider is unavailable: " .. unavailable)
    end
    return newHttpClient({timeoutms = 10000, maxconnections = 8, maxconnectionsperhost = 8,})
end

local function endpoint(path)
    return assert(require("io.internal.uri").newuri("http://127.0.0.1:" .. port .. path))
end

local function readAll(body, chunkSize)
    local destination = require("bytes").Buffer.create()
    while true do
        local count, reason = body:readinto(destination, destination:len(), chunkSize)
        assert(count, reason)
        if count == 0 then
            break
        end
    end

    return destination
end

function M.smallInlineRequestsUseThePooledPublicPath()
    local client = ready()
    local payload = string.rep("abcd", 1024)
    local response, reason = client:send({url = endpoint("/echo"), method = "POST", body = payload,})
    assert(response, reason)
    local output = readAll(response.body, #payload)
    test.eq(output:tostring(), payload)
    test.eq(response.body:read(1), "")
    response:close()
    output:close()
    client:close()
end

function M.aLargeReadUpperBoundKeepsItsScratchBufferBounded()
    local client = ready()
    local response, reason = client:send({url = endpoint("/small")})
    assert(response, reason)
    test.eq(response.body:read(2 ^ 40), "small response\n")
    test.eq(response.body:read(1), "")
    response:close()
    client:close()
end

function M.aLargeReadIntoUpperBoundDoesNotGrowTheDestinationBeforeProgress()
    local client = ready()
    local response, reason = client:send({url = endpoint("/small")})
    assert(response, reason)
    local destination = require("bytes").Buffer.create("|")
    local limit = 1024 * 1024
    while true do
        local offset = destination:len()
        local count, why = response.body:readinto(destination, offset, limit)
        assert(count, why)
        if count == 0 then
            break
        end
    end
    test.eq(destination:tostring(), "|small response\n")
    assert(destination:capacity() < limit, "the maximum requested count is not a destination size")
    destination:close()
    response:close()
    client:close()
end

-- base-passes: The shared cursor must survive the readinto change.
function M.bodySpanBufferAndTransferReadsShareOneCursor()
    local client = ready()
    local response, reason = client:send({url = endpoint("/small")})
    assert(response, reason)
    local bytes = require("bytes")
    local prefix = bytes.Buffer.create()
    local lease = prefix:reserve(1)
    local output = lease:span()
    test.eq(response.body:readspan(output), 1)
    output:drop()
    lease:commit(1)
    test.eq(prefix:tostring(), "s")

    local surrounded = bytes.Buffer.create("---")
    test.eq(response.body:readinto(surrounded, 1, 1), 1)
    test.eq(surrounded:tostring(), "-m-")
    local suffix = bytes.Buffer.create()
    local writer = suffix:writer()
    test.eq(response.body:transferto(writer), #"all response\n")
    writer:close()
    test.eq(suffix:tostring(), "all response\n")
    test.eq(response.body:readinto(surrounded, 1, 1), 0)
    test.eq(surrounded:tostring(), "-m-")

    suffix:close()
    surrounded:close()
    prefix:close()
    response:close()
    test.eq(client:pending(), 0)
    client:close()
end

function M.buffersViewsAndFilesKeepTheirConcreteUploadPaths()
    local client = ready()
    local payload = string.rep("concrete-", 8192)
    local buffer = require("bytes").Buffer.create(payload)
    for _, body in ipairs({buffer, buffer:span()}) do
        local response, reason = client:send({url = endpoint("/echo"), method = "POST", body = body,})
        assert(response, reason)
        local echoed = readAll(response.body, 32768)
        test.eq(echoed:tostring(), payload)
        echoed:close()
        response:close()
    end
    buffer:close()

    local path = root .. "/upload.bin"
    local file = assert(io.open(path, "wb"))
    file:write(payload)
    file:close()
    local response, reason = client:send({
        url = endpoint("/echo"),
        method = "POST",
        body = http.file(require("io").Path.of(path), "application/octet-stream"),
    })
    assert(response, reason)
    local echoed = readAll(response.body, 32768)
    test.eq(echoed:tostring(), payload)
    echoed:close()
    response:close()
    client:close()
end

function M.selectivelyInsecureClientsRerouteEveryRedirect()
    if unavailable then
        test.suite.skip("the HTTP provider is unavailable: " .. unavailable)
    end
    local client = newHttpClient({insecurehosts = {"127.0.0.1"}, headers = {Authorization = "secret"},})
    local response, reason = client:send({url = endpoint("/redirect")})
    assert(response, reason)
    test.eq(response.url:host(), "localhost")
    test.eq(response.body:read(16), "none")
    test.eq(response.body:read(1), "")
    response:close()
    client:close()
    -- A second client must follow its own redirect after the first client has
    -- closed. The hop re-enters send through `self`, and a lowering that parked
    -- the first caller's receiver in a module-wide cache would dispatch this
    -- client's hop through the closed one.
    local second = newHttpClient({insecurehosts = {"127.0.0.1"}, headers = {Authorization = "secret"},})
    local followed, why = second:send({url = endpoint("/redirect")})
    assert(followed, why)
    test.eq(followed.url:host(), "localhost")
    test.eq(followed.body:read(16), "none")
    followed:close()
    second:close()
end

-- The hop from 127.0.0.1 to localhost changes the origin, so the cookie has
-- to be stripped before the second request goes out, the way the authorization
-- header already is in the test above.
function M.selectivelyInsecureClientsStripCookiesAcrossOrigins()
    if unavailable then
        test.suite.skip("the HTTP provider is unavailable: " .. unavailable)
    end
    local client = newHttpClient({insecurehosts = {"127.0.0.1"}, headers = {Cookie = "session=secret"},})
    local response, reason = client:send({url = endpoint("/redirect-cookie")})
    assert(response, reason)
    test.eq(response.url:host(), "localhost")
    test.eq(response.body:read(64), "none")
    test.eq(response.body:read(1), "")
    response:close()
    client:close()
end

-- The documented rule holds on every client, not only a selectively insecure
-- one: a hop to another origin carries its own Host and no Referer, which
-- would hand the new origin the first URL's query.
function M.aCrossOriginRedirectCarriesNeitherTheOldHostNorAReferer()
    local client = ready()
    local response, reason = client:send({
        url = endpoint("/redirect-host?token=first"),
        headers = {Host = "127.0.0.1:" .. port},
    })
    assert(response, reason)
    test.eq(response.url:host(), "localhost")
    test.eq(response.body:read(64), "localhost:" .. port .. " none")
    response:close()
    client:close()
end

-- A request past its deadline is a timeout, which a caller tells from any other
-- failure by its kind rather than by the transport's words.
function M.aRequestPastItsDeadlineIsATimeout()
    if unavailable then
        test.suite.skip("the HTTP provider is unavailable: " .. unavailable)
    end
    local client = newHttpClient({timeoutms = 200})
    local response, reason = client:send({url = endpoint("/slow")})
    test.eq(response, nil)
    assert(reason ~= nil, "the request failed")
    test.eq(reason.kind, "timeout")
    test.eq(tostring(reason), reason.message)
    client:close()
end

-- The bound is this side's as well: a chain past it answers this module's own
-- reason, which it can only do when each hop is its own request.
function M.selectivelyInsecureClientsEnforceMaxRedirectsThemselves()
    if unavailable then
        test.suite.skip("the HTTP provider is unavailable: " .. unavailable)
    end
    local client = newHttpClient({insecurehosts = {"127.0.0.1"}, maxredirects = 2,})
    local response, reason = client:send({url = endpoint("/loop")})
    test.eq(response, nil)
    test.eq(tostring(reason), "HTTP request exceeded maxRedirects")
    test.eq(reason.kind, "limit")
    test.eq(client:pending(), 0)
    -- One request per hop and no more: the initial request and two follows. A
    -- transport following on its own would ask the server for every hop it
    -- chained before this side saw a status at all.
    local counted = assert(client:send({url = endpoint("/loop-count")}))
    test.eq(counted.body:read(16), "3")
    counted:close()
    client:close()
end

-- Cancellation raises out of the parked wait for the response headers, and the
-- request being abandoned has to close its transfer on the way out: the live
-- table's strong reference otherwise keeps the native transfer and its
-- connection until the client itself closes.
function M.aCancelledPlainRequestReleasesItsTransfer()
    local client = ready()
    local value = tasks.race({
        function()
            return client:send({url = endpoint("/slow")})
        end,
        function()
            return "settled first"
        end,
    })
    test.eq(value, "settled first")
    test.eq(next(client._native._byHandle), nil, "the abandoned transfer left the client's live table")
    client:close()
end

function M.aCancelledStreamingUploadReleasesItsReaderAndTransfer()
    local client = ready()
    local calls = 0
    local total = 64 * 1024 * 1024
    local reader = {
        readinto = function(_self, destination, offset, count)
            calls = calls + 1
            local length = math.min(count, 64 * 1024)
            destination:resize(offset + length);
            destination:writestring(offset, string.rep("u", length))

            return length
        end,
        read = function()
            error("readInto is the upload path")
        end,
        close = function()
            return true
        end,
    }
    local value = tasks.race({
        function()
            return client:send({url = endpoint("/slow-upload"), method = "POST", body = http.reader(reader, total),})
        end,
        function()
            return "settled first"
        end,
    })
    test.eq(value, "settled first")
    test.eq(next(client._native._byHandle), nil, "the cancelled upload left no live native transfer")
    assert(calls * 64 * 1024 < total, "the cancelled upload stopped before consuming its reader")
    client:close()
end

function M.closingAResponseCancelsItsPendingBody()
    local client = ready()
    local response, reason = client:send({url = endpoint("/slow-body")})
    assert(response, reason)
    local value = tasks.race({
        function()
            return response.body:read(64)
        end,
        function()
            return "settled first"
        end,
    })
    test.eq(value, "settled first")
    response:close()
    test.eq(next(client._native._byHandle), nil, "closing the response retired its pending body transfer")
    client:close()
end

function M.genericReadersAndLargeDownloadsStayProgressive()
    local client = ready()
    local payload = string.rep("reader-", 8192)
    local reader = buffers.Reader.of(payload)
    local response, reason = client:send({
        url = endpoint("/echo"),
        method = "POST",
        body = http.reader(reader, #payload, "application/octet-stream"),
    })
    assert(response, reason)
    local echoed = readAll(response.body, 32768)
    test.eq(echoed:tostring(), payload)
    response:close()
    echoed:close()

    response, reason = client:send({url = endpoint("/large")})
    assert(response, reason)
    test.eq(response:header("x-repeated"), "one, two")
    local repeated = response:headervalues("X-Repeated")
    test.eq(#repeated, 2)
    test.eq(repeated[1], "one")
    test.eq(repeated[2], "two")
    local downloaded = require("bytes").Buffer.create(4 * 1024 * 1024)
    local writer = downloaded:writer()
    local copied, copyReason = response.body:transferto(writer)
    assert(copied, copyReason)
    test.eq(copied, 4 * 1024 * 1024)
    writer:close()
    test.eq(downloaded:len(), 4 * 1024 * 1024)
    test.eq(downloaded:readstring(0, 16), "0123456789abcdef")
    test.eq(downloaded:readstring(downloaded:len() - 16, 16), "0123456789abcdef")
    response:close()
    downloaded:close()
    test.eq(client:pending(), 0)
    client:close()
end

-- A file satisfies the same checked span contract as every other destination.
function M.aBodyTransfersIntoAFileThroughCheckedSpans()
    local client = ready()
    local response, reason = client:send({url = endpoint("/large")})
    assert(response, reason)

    local target = root .. "/downloaded.bin"
    local file, openReason = io.open(target, "wb")
    assert(file, openReason)
    local writer = file:writer()
    local copied, copyReason = response.body:transferto(writer)
    assert(copied, copyReason)
    test.eq(copied, 4 * 1024 * 1024)
    writer:close()
    file:close()

    local handle = assert(io.open(target, "rb"))
    local written = handle:read("*a")
    handle:close()
    test.eq(#written, 4 * 1024 * 1024)
    test.eq(written:sub(1, 16), "0123456789abcdef")
    test.eq(written:sub(-16), "0123456789abcdef")

    response:close()
    client:close()
end

function M.shortReaderChunksUseTheWholeByteBoundedUploadWindow()
    local client = ready()
    local payload = string.rep("x", 20000)
    local at = 1
    local calls = 0
    local reader = {
        readinto = function(_self, destination, offset)
            calls = calls + 1
            if at > #payload then
                return 0
            end
            destination:resize(offset + 1);
            destination:writestring(offset, payload:sub(at, at))
            at = at + 1

            return 1
        end,
        read = function(_self, count)
            calls = calls + 1
            if at > #payload then
                return ""
            end
            local chunk = payload:sub(at, at + count - 1)
            at = at + #chunk

            return chunk
        end,
        close = function()
            return true
        end,
    }
    local started = os.monotonic()

    -- A timeout, in the send or in reading the echo, reports where the time
    -- went: the wall time and how many reader calls the upload made (#737).
    local function failed(reason)
        error(
            string.format(
                "%s after %.0f ms, %d reader calls, %d of %d bytes read",
                tostring(reason),
                os.monotonic() - started,
                calls,
                at - 1,
                #payload
            ),
            2
        )
    end

    local response, reason = client:send({
        url = endpoint("/echo"),
        method = "POST",
        body = http.reader(reader, #payload),
    })
    if not response then
        failed(reason)
    end
    local read, echoed = pcall(readAll, response.body, 32768)
    if not read then
        failed(echoed)
    end
    test.eq(echoed:tostring(), payload)
    echoed:close()
    response:close()
    client:close()
end

-- A reader that produces more than its body declared fails the request. The
-- peer never answers, so nothing but the declaration can stop the excess.
function M.aReaderBodyLongerThanItsDeclarationFails()
    local client = ready()
    local declared = 4096
    local reader = buffers.Reader.of(string.rep("a", declared) .. "EXTRA")
    local response, reason = client:send({
        url = endpoint("/slow-upload"),
        method = "POST",
        body = http.reader(reader, declared),
    })
    test.eq(response, nil)
    test.eq(tostring(reason), "the upload is longer than its declared 4096 bytes")
    test.eq(client:pending(), 0)
    client:close()
end

-- A declared length with no body at all would leave the peer waiting for bytes
-- that never come, until the request timed out.
function M.aContentLengthWithoutABodyIsRefused()
    local client = ready()
    local response, reason = client:send({url = endpoint("/small"), headers = {["Content-Length"] = "5"},})
    test.eq(response, nil)
    test.eq(tostring(reason), "Content-Length does not match the request body")
    client:close()
end

-- A device has no length to send; it used to go out as an empty body.
function M.aFileBodyThatIsNotARegularFileIsRefused()
    local client = ready()
    -- A device where there is one. Windows has no /dev/null: the path names
    -- \dev\null on whatever drive the run is on. A directory stands in there.
    local windows = package.config:sub(1, 1) == "\\"
    local path = windows and HERE or "/dev/null"
    local response, reason = client:send({url = endpoint("/echo"), method = "POST", body = http.file(path),})
    test.eq(response, nil)
    assert(reason and tostring(reason):has("is not a regular file"), tostring(reason))
    client:close()
end

function M.anEarlyResponseStopsReadingTheRequestBody()
    local client = ready()
    -- /early answers without ever reading the upload, so what the client can send
    -- is bounded by the kernel buffers between them rather than by which side the
    -- scheduler ran first. A gibibyte is orders of magnitude past any buffer those
    -- can grow to, so a run that consumed the reader consumed it because the
    -- transport ignored the response, not because it was quick.
    local total, calls = 1024 * 1024 * 1024, 0
    local reader = {
        readinto = function(_self, destination, offset, count)
            calls = calls + 1
            local length = math.min(count, 4096, total - (calls - 1) * 4096)
            if length <= 0 then
                return 0
            end
            destination:resize(offset + length);
            destination:writestring(offset, string.rep("x", length))

            return length
        end,
        read = function()
            error("readInto is the upload path")
        end,
        close = function()
            return true
        end,
    }
    local response, reason = client:send({
        url = endpoint("/early"),
        method = "POST",
        body = http.reader(reader, total),
    })
    assert(response, reason)
    test.eq(response.status, 413)
    assert(calls * 4096 < total, ("the reader kept going past the answer: %d of %d bytes"):format(calls * 4096, total))
    test.eq(response.body:read(1), "")
    response:close()
    client:close()
end

function M.aTecsStyleHandlerOnlyNeedsNonblockingHostPolls()
    local client = ready()
    local handler = {
        canpark = function()
            return true
        end,
        shutdown = function()
        end,
        park = function(_self, waiting, cancel)
            local started = os.clock()
            while not waiting:ready() do
                suspensionHost.poll()
                if os.clock() - started > 5 then
                    cancel()
                    error("the loopback HTTP wait did not become ready", 0)
                end
            end
        end,
    }
    local installation = suspensionHost.install(handler)
    local ok, response, reason = pcall(function()
        return client:send({url = endpoint("/small")})
    end)
    installation:close()
    assert(ok, response)
    assert(response, reason)
    test.eq(response.body:read(64), "small response\n")
    test.eq(response.body:read(1), "")
    response:close()
    client:close()
end

function M.admissionParksUntilAnUnreadBodyReleasesItsSlot()
    if unavailable then
        test.suite.skip("the HTTP provider is unavailable: " .. unavailable)
    end
    local client = newHttpClient({maxpendingrequests = 1, timeoutms = 10000})
    local first = assert(client:send({url = endpoint("/large")}))
    test.eq(client:pending(), 1)
    local released = false
    local handler = {
        canpark = function()
            return true
        end,
        shutdown = function()
        end,
        park = function(_self, waiting, cancel)
            if waiting.operation == "HTTP request admission" and not released then
                released = true
                first:close()
            end
            local started = os.clock()
            while not waiting:ready() do
                suspensionHost.poll()
                if os.clock() - started > 5 then
                    cancel()
                    error("HTTP admission did not resume", 0)
                end
            end
        end,
    }
    local installation = suspensionHost.install(handler)
    local ok, second, reason = pcall(function()
        return client:send({url = endpoint("/small")})
    end)
    installation:close()
    assert(ok, second)
    assert(second, reason)
    assert(released, "the second request parked behind the unread body")
    test.eq(second.body:read(64), "small response\n")
    second:close()
    client:close()
end

function M.thePublicModuleAndNativeProviderHaveSeparateFeatureDependencies()
    ready():close()
    test.eq(native.forModule("io.http"), "runtime.http")
    local feature = assert(native.feature("native.http"))
    test.eq(feature.providerFeature, "http")
    test.eq(feature.runtimeModule, "nupp.runtime.provider.nativehttp")
    local expanded = native.expand({["native.http"] = true})
    assert(expanded["runtime.suspension"])
    assert(expanded["stdlib.io"])
end

return M
