-- The sharing pilot's disposable local server. Its clients are in sharedclient.lua.
--
-- specs/todo/compiler/shared-incremental-compiler.md compares one-shot commands
-- with one retained compiler served to several clients at once. This is that
-- server: one language session, the state owner for one project, behind a
-- local socket. It has no discovery, autostart, lifecycle or public protocol;
-- a client connects to the socket it was told about and speaks JSON-RPC.
--
-- Framing is the client's: an LSP or CLI client writes `Content-Length`
-- frames, and an MCP client writes one JSON message per line, as MCP's stdio
-- transport does. The first byte of a connection says which. Both carry the
-- same operations, the session's own methods, so the MCP client publishes no
-- tool names or schema of its own. `textDocument/diagnostic` is answered here
-- from what the session published, for a client that asks for diagnostics
-- rather than waiting for them.
--
-- What each client sees is its own:
--
-- - A client's view is the documents it opened. A request about a document it
--   has not opened reads that file from disk, which is what a CLI or MCP
--   client always does. Before each piece of work the server makes the
--   session's open documents that client's view, so two editors' buffers never
--   overwrite one another and an agent never sees an editor's unsaved text.
-- - One piece of work runs at a time, the single mutation owner. Editor work
--   goes ahead of CLI and MCP work, but never more than `FAIRNESS` items in a
--   row while those wait.
-- - Equivalent pure requests coalesce: a second client asking the same thing
--   of the same view waits on the first's answer. A cancellation answers the
--   client that sent it and stops the work only when nobody else waits on it.
-- - Every piece of work first compares the files the session's graphs read
--   with what is on disk now and reports what differs as watched-file
--   changes, so a missed watcher event costs a comparison, not a stale answer.
-- - A client names its compiler at `initialize`. One whose compiler differs
--   from the server's is refused: retained state is only good for the
--   compiler that computed it.
--
-- The socket and every byte through it go through the network provider's
-- readiness probes, which never block, so long work can read cancellations
-- and edits at the points it offers (`Host.pump`) without a second thread.
local fs = require("nupp.compiler.fs")
local lsp = require("nupp.tools.lsp")
local transport = require("nupp.tools.lsp.transport")
local text = require("nupp.tools.lsp.text")
local json = require("nupp.tools.lsp.wire").json
local net = require("nupp.runtime.provider.nativenet")
local clock = require("nupp.runtime.provider.wallclock")

local regex = require("regex")
local RECEIVEPATTERN = regex.compile([=[^[[:space:]]*\{]=])
local NONSPACEPATTERN = regex.compile([=[[^[:space:]]]=])
local SPELLEDPATTERN = regex.compile([[/+]])

local M = {}

-- How many editor items run in a row while CLI or MCP work waits.
M.FAIRNESS = 4

-- The most items one client may have queued, and the most bytes the server
-- holds unsent for one; past either the client is answered with an error or
-- dropped, rather than the server growing without bound.
M.MAX_QUEUED = 64
M.MAX_UNSENT = 256 * 1024 * 1024

-- JSON-RPC errors this server answers with beyond the session's own.
M.CANCELLED = -32800
M.CONTENT_MODIFIED = -32801
M.COMPILER_DIFFERS = -32001
M.ROOT_DIFFERS = -32002
M.QUEUE_FULL = -32003

local READ_SIZE = 65536

-- Requests that only read, so two equal ones can share an answer.
local PURE = {
    ["textDocument/references"] = true,
    ["textDocument/definition"] = true,
    ["textDocument/hover"] = true,
    ["textDocument/documentSymbol"] = true,
    ["textDocument/diagnostic"] = true,
    ["workspace/symbol"] = true,
    ["nupp/artifact"] = true,
    ["nupp/artifacts"] = true,
}

-- What this process's compiler is, as a module build names it: the checker and
-- what it reaches, the carried declarations, and the runtime.
function M.compilerIdentity()
    local cache = require("nupp.tools.build.cache")
    local fingerprint = require("nupp.compiler.project.fingerprint")

    return cache.moduleCompilerFingerprint(fingerprint.sharedCacheDir()) .. "/" .. fingerprint.runtimeidentity()
end

local function frame(framing, message)
    local body = json.encodevalue(message)
    if framing == "lines" then
        return body .. "\n"
    end

    return "Content-Length: " .. #body .. "\r\n\r\n" .. body
end

-- One end of a connection over a provider stream: bytes in through `framing`,
-- messages out through the same. Reading never blocks.
local function endpoint(handle, framing)
    local self = {handle = handle, framing = framing, unsent = "", ended = false, failed = nil}
    local frames = transport.new()
    local lines = ""

    -- Messages complete so far, read without blocking. A malformed one is a
    -- `transport.Malformed`; a broken stream sets `failed`.
    function self.receive()
        local got = {}
        while not self.ended and not self.failed do
            local chunk, why = net:read(handle, READ_SIZE)
            if chunk == nil then
                self.failed = why or "read failed"
                break
            end
            if chunk == "" then
                self.ended = net:ended(handle)
                break
            end

            if self.framing == nil then
                self.framing = RECEIVEPATTERN:test(chunk) and "lines" or "headers"
            end
            if self.framing == "lines" then
                lines = lines .. chunk
                if #lines > transport.MAX_FRAME then
                    self.failed = "a line is longer than a frame may be"
                end
            else
                self.failed = frames.feed(chunk)
            end
        end
        if self.framing == "lines" then
            while true do
                local at = lines:index("\n")
                if not at then
                    break
                end
                local line = lines:sub(1, at - 1)
                lines = lines:sub(at + 1)
                if NONSPACEPATTERN:test(line) then
                    local message, invalid = json.decodevalue(line, json.NULL)
                    if invalid ~= nil or type(message) ~= "table" then
                        message = {malformed = true, code = -32700, message = "line is not a JSON message"}
                    end
                    got[#got + 1] = message
                end
            end
        else
            while frames.pending() do
                got[#got + 1] = frames.take()
            end
        end

        return got
    end

    -- Whether a cancellation of request `id` has been read, forgetting it once
    -- asked. The header transport records a `$/cancelRequest` as it reads it
    -- rather than handing it on; a line is handed on like any message.
    function self.cancelled(id)
        if frames.isCancelled(id) then
            frames.clearCancelled(id)
            return true
        end

        return false
    end

    function self.send(message)
        self.unsent = self.unsent .. frame(self.framing, message)
        if not self.holding then
            self.flush()
        end
    end

    -- Hands the provider what it will take now; the rest waits for the next call.
    function self.flush()
        if #self.unsent == 0 or self.failed then
            return
        end
        local wrote, why = net:write(handle, self.unsent)
        if wrote == nil then
            self.failed = why or "write failed"
            return
        end
        self.unsent = self.unsent:sub(wrote + 1)
        if #self.unsent > M.MAX_UNSENT then
            self.failed = "the peer is not reading its answers"
        end
    end

    function self.close()
        net:closestream(handle)
    end

    return self
end

-- Every project source on disk now, as a set of the paths the environment
-- spells them by. The environment lists a project once and keeps the list, so
-- this walks its roots again, as a fresh run's discovery would: dot
-- directories and the build output are not source. The second set is the files
-- that answer a `require` without being in the environment's list: declarations
-- and Lua modules.
local function sources(env)
    local envMod = require("nupp.compiler.project.env")
    local outDir = envMod.outDir(env)
    local found, unlisted = {}, {}
    for _, root in ipairs(env.roots or {}) do
        local listed = fs.listFiles(root, function(name, path)
            return name:sub(1, 1) == "." or fs.normalize(path) == fs.normalize(outDir)
        end)
        for _, path in ipairs(listed) do
            local spelled = (SPELLEDPATTERN:replace(path:replace("\\", "/"), "/"):cutprefix("./")):replace("/./", "/")
            if path:endswith(".d.nupp") or (path:endswith(".lua") and not ("/" .. path):endswith("/nupp.lua")) then
                unlisted[spelled] = true
            elseif path:endswith(".nupp") then
                found[spelled] = true
            end
        end
    end

    return found, unlisted
end

local function digestOf(value)
    return require("nupp.compiler.hash").digest(value)
end

local function sortedKeys(map)
    local keys = {}
    for key in pairs(map) do
        keys[#keys + 1] = key
    end
    table.sort(keys)

    return keys
end

--- A server for the project at `options.root`, listening where `options.listen`
--- says: `{path = ...}` for a local socket, `{host = "127.0.0.1", port = 0}`
--- where there is none. `options.compiler` is the identity clients must name
--- (defaults to this process's); `options.log`, when given, is called with one
--- table per piece of work saying where its time went.
function M.new(options)
    local root = fs.absolute(assert(options.root, "a server serves one project"))
    local canonicalRoot = fs.canonical(root)
    local compiler = options.compiler or M.compilerIdentity()
    local log = options.log
    local listener, listenProblem
    if options.listen.path then
        listener, listenProblem = net:listenpath(options.listen.path, 64)
    else
        assert(options.listen.host == "127.0.0.1" or options.listen.host == "::1", "the pilot listens on loopback only")
        listener, listenProblem = net:listen(options.listen.host, options.listen.port or 0, 64, false)
    end
    assert(listener, listenProblem)

    local server = {stats = {items = 0, coalesced = 0, cancelled = 0, abandoned = 0, reconciles = 0, rebuilt = 0}}
    local connections = {}
    local nextConnection = 0
    local queue = {}
    local interactiveStreak = 0
    local current = nil
    local nextServerId = 0
    local session, graphs, unlisted, applied, published, manifests, capabilities
    local onPump = nil

    -- Where this server can be reached.
    function server.address()
        if options.listen.path then
            return {path = options.listen.path}
        end

        return {host = options.listen.host, port = net:listenerport(listener)}
    end

    -- Called at each point long work offers, before reading what arrived, with
    -- the item and whether its request is being answered rather than prepared
    -- for; a test uses it to have a client act while the work runs.
    function server.onPump(fn)
        onPump = fn
    end

    -- What the session says, routed to the clients of the work in hand.
    local function emit(message)
        if message.method == "textDocument/publishDiagnostics" then
            local params = message.params
            published[params.uri] = {params = params, encoded = json.encodevalue(params)}
            return
        end
        if current == nil then
            return
        end
        if message.id ~= nil and message.id == current.serverId and message.method == nil then
            if current.capabilities then
                capabilities = message.result.capabilities
            end
            current.answer = {result = message.result, error = message.error}
            return
        end
        if message.method ~= nil and message.id == nil then
            for _, waiter in ipairs(current.waiters) do
                if waiter.conn.interactive then
                    waiter.conn.endpoint.send(message)
                end
            end
        end
    end

    local poll

    local host = {
        currentId = nil,
        cancellation = {},
        pump = function()
            if onPump then
                onPump(current and current.item, current ~= nil and current.dispatching == true)
            end
            poll()
        end,
        cancelled = function()
            local abandon = current ~= nil and current.dispatching == true and current.cancelled
            if abandon and not current.abandoned then
                current.abandoned = true
                server.stats.abandoned = server.stats.abandoned + 1
            end

            return abandon
        end,
        cancel = function()
        end,
        isCancelled = function(id)
            return current ~= nil and current.serverId == id and current.cancelled == true
        end,
        clearCancelled = function()
        end,
        documentVersion = function(uri)
            return current and current.conn.versions[uri] or nil
        end,
        observeGraph = function(graphRoot, inc)
            graphs[graphRoot] = inc
            unlisted[graphRoot] = select(2, sources(inc.env))
        end,
    }

    -- The retained state: one session, its graphs, the documents it has open
    -- and the last diagnostics it published for each. Built at start and again
    -- after an eviction.
    local function build()
        graphs, unlisted, applied, published, manifests = {}, {}, {}, {}, {}
        session = lsp.newSession(root, emit, host)
        nextServerId = nextServerId + 1
        -- The capabilities every client is told are the session's own.
        current = {serverId = nextServerId, waiters = {}, conn = {versions = {}}, capabilities = true}
        session.dispatch({jsonrpc = "2.0", id = nextServerId, method = "initialize", params = {}})
        current = nil
        session.dispatch({jsonrpc = "2.0", method = "initialized", params = {}})
    end

    build()

    local function sessionNotify(method, params)
        session.dispatch({jsonrpc = "2.0", method = method, params = params})
    end

    ---------------------------------------------------------------------
    -- What changed on disk
    ---------------------------------------------------------------------

    -- Compares every file a graph read, project sources and external inputs
    -- alike, with the disk, and every project file the disk now has with the
    -- ones the graph knows. Returns the changes reported to the session.
    local function reconcile()
        server.stats.reconciles = server.stats.reconciles + 1
        local changes = {}
        local seen = {}

        local function report(path, kind)
            if not seen[path] then
                seen[path] = true
                changes[#changes + 1] = {uri = text.pathToUri(path), type = kind}
            end
        end

        for _, graphRoot in ipairs(sortedKeys(graphs)) do
            local inc = graphs[graphRoot]
            -- What the graph read from disk is in its memos: the text of each
            -- source and each external input it took, which is exactly what a
            -- change on disk could make stale. A file it never read cannot be.
            -- Read from the memo table rather than through a query, which
            -- would read the file or check the module to answer.
            local overlays = inc.q.inputs.fileText or {}
            for _, name in ipairs({"fileText", "externalFile"}) do
                for path, memo in pairs(inc.q.memo[name] or {}) do
                    if overlays[path] == nil and not applied[text.pathToUri(path)] then
                        local disk = fs.readFile(path)
                        if disk ~= memo.value then
                            report(path, disk == nil and 3 or 2)
                        end
                    end
                end
            end
            local listed, declarations = sources(inc.env)
            local known = {}
            for _, path in ipairs(inc.projectFiles()) do
                known[path] = true
                if not listed[path] and overlays[path] == nil then
                    report(path, 3)
                end
            end
            for path in pairs(listed) do
                if not known[path] then
                    report(path, 1)
                end
            end
            for path in pairs(declarations) do
                if not unlisted[graphRoot][path] then
                    report(path, 1)
                end
            end
            for path in pairs(unlisted[graphRoot]) do
                if not declarations[path] then
                    report(path, 3)
                end
            end
            unlisted[graphRoot] = declarations
            -- The manifest is not a file a graph reads through its queries: it
            -- was read when the graph was built, so it is compared with what it
            -- held then.
            local manifest = fs.join(graphRoot, "nupp.lua")
            local manifestText = fs.readFile(manifest) or false
            if manifests[graphRoot] == nil then
                manifests[graphRoot] = manifestText
            elseif manifestText ~= manifests[graphRoot] then
                manifests[graphRoot] = manifestText
                report(manifest, manifestText and 2 or 3)
            end
        end
        if #changes > 0 then
            sessionNotify("workspace/didChangeWatchedFiles", {changes = changes})
        end

        return changes
    end

    ---------------------------------------------------------------------
    -- Views
    ---------------------------------------------------------------------

    -- The documents a request is answered over: the client's open ones, and
    -- the file the request is about read from disk when the client has not
    -- opened it.
    local function viewFor(item)
        local view = {}
        for uri, doc in pairs(item.conn.view) do
            view[uri] = doc
        end
        local params = item.message and item.message.params
        local uri = type(params) == "table" and type(params.textDocument) == "table" and params.textDocument.uri
        if type(uri) == "string" and not view[uri] then
            local bytes = fs.readFile(text.uriToPath(uri))
            if bytes ~= nil then
                view[uri] = {text = bytes, version = 0, disk = true}
            end
        end

        return view
    end

    local function viewKey(view)
        local parts = {}
        for _, uri in ipairs(sortedKeys(view)) do
            parts[#parts + 1] = uri .. "\0" .. digestOf(view[uri].text)
        end

        return table.concat(parts, "\0")
    end

    -- Makes the session's open documents exactly `view`.
    local function apply(view)
        for _, uri in ipairs(sortedKeys(applied)) do
            if not view[uri] then
                applied[uri] = nil
                sessionNotify("textDocument/didClose", {textDocument = {uri = uri}})
            end
        end
        for _, uri in ipairs(sortedKeys(view)) do
            local want, have = view[uri], applied[uri]
            if not have then
                sessionNotify("textDocument/didOpen", {
                    textDocument = {uri = uri, languageId = "nupp", version = want.version, text = want.text},
                })
            elseif have.text ~= want.text or have.version ~= want.version then
                sessionNotify("textDocument/didChange", {
                    textDocument = {uri = uri, version = want.version},
                    contentChanges = {{text = want.text}},
                })
            end
            applied[uri] = {text = want.text, version = want.version}
        end
    end

    -- Sends an editor the diagnostics of its documents it has not seen yet.
    local function forwardDiagnostics(conn)
        if not conn.interactive or conn.closed then
            return
        end
        for uri, doc in pairs(conn.view) do
            local latest = published[uri]
            if latest and latest.params.version == doc.version and conn.sent[uri] ~= latest.encoded then
                conn.sent[uri] = latest.encoded
                conn.endpoint.send({
                    jsonrpc = "2.0",
                    method = "textDocument/publishDiagnostics",
                    params = latest.params
                })
            end
        end
    end

    ---------------------------------------------------------------------
    -- Work
    ---------------------------------------------------------------------

    local function answerError(conn, id, code, message)
        conn.endpoint.send({jsonrpc = "2.0", id = id, error = {code = code, message = message}})
    end

    local function itemKey(item, view)
        if item.kind ~= "request" or not PURE[item.message.method] then
            return nil
        end

        return item.message.method .. "\0" .. json.encodevalue(
            item.message.params or json.NULL
        ) .. "\0" .. viewKey(view)
    end

    local function take()
        if #queue == 0 then
            return nil
        end
        local bulkAt, interactiveAt = nil, nil
        for index, item in ipairs(queue) do
            if item.conn.interactive then
                interactiveAt = interactiveAt or index
            else
                bulkAt = bulkAt or index
            end
        end
        local at = interactiveAt
        if not at or (bulkAt and interactiveStreak >= M.FAIRNESS) then
            at = bulkAt
        end
        interactiveStreak = queue[at].conn.interactive and interactiveStreak + 1 or 0

        return table.remove(queue, at)
    end

    -- How many modules every graph has parsed and checked so far, so a piece
    -- of work can say how many it redid.
    local function work()
        local parsed, checked = 0, 0
        for _, inc in pairs(graphs) do
            parsed = parsed + (inc.q.stats.parse or 0)
            checked = checked + (inc.q.stats.checkModule or 0)
        end

        return parsed, checked
    end

    local function process(item)
        local parsedBefore, checkedBefore = work()
        local started = clock.now()
        local record = {
            kind = item.kind,
            method = item.message and item.message.method,
            conn = item.conn.id,
            queuedMs = started - item.queuedAt,
        }
        server.stats.items = server.stats.items + 1
        nextServerId = nextServerId + 1
        -- The work in hand from here on, so a cancellation read while the
        -- disk is compared or the view applied finds it. Only the request
        -- itself is abandoned: a view half applied would leave the session's
        -- documents unlike the view it records.
        current = {serverId = nextServerId, item = item, conn = item.conn, cancelled = false}
        current.waiters = item.kind == "request" and {item} or {}
        -- The bytes this request is about are read once, here, and equal
        -- requests over the same bytes join it before any work starts.
        local view = viewFor(item)
        local key = itemKey(item, view)
        if key then
            for index = #queue, 1, -1 do
                local other = queue[index]
                if other.kind == "request" and itemKey(other, viewFor(other)) == key then
                    table.remove(queue, index)
                    table.insert(current.waiters, other)
                    server.stats.coalesced = server.stats.coalesced + 1
                end
            end
        end
        record.waiters = #current.waiters
        local changes = reconcile()
        local reconciled = clock.now()
        record.reconcileMs = reconciled - started
        record.diskChanges = #changes
        apply(view)
        local applyDone = clock.now()
        record.applyMs = applyDone - reconciled
        if item.kind == "request" then
            local message = item.message
            if #current.waiters == 0 then
                current.cancelled = true
            elseif message.method == "textDocument/diagnostic" then
                local latest = published[message.params.textDocument.uri]
                current.answer = {
                    result = {kind = "full", items = latest and latest.params.diagnostics or json.asarray({})}
                }
            else
                current.dispatching = true
                host.currentId = current.serverId
                session.dispatch({
                    jsonrpc = "2.0",
                    id = current.serverId,
                    method = message.method,
                    params = message.params
                })
                host.currentId = nil
                current.dispatching = false
            end
            -- A file read from disk for this request that changed while it was
            -- answered: the answer is about bytes that are no longer there, so
            -- the client is told to ask again rather than given it.
            local uri = type(message.params) == "table"
                and type(message.params.textDocument) == "table"
                and message.params.textDocument.uri
            record.superseded = type(uri) == "string"
                and view[uri] ~= nil
                and view[uri].disk == true
                and fs.readFile(text.uriToPath(uri)) ~= view[uri].text
            local answer = current.answer
            if record.superseded then
                answer = {error = {code = M.CONTENT_MODIFIED, message = "the file changed while it was answered"}}
            end
            for _, waiter in ipairs(current.waiters) do
                if answer then
                    waiter.conn.endpoint.send({
                        jsonrpc = "2.0",
                        id = waiter.message.id,
                        result = answer.result,
                        error = answer.error,
                    })
                end
                forwardDiagnostics(waiter.conn)
            end
            record.cancelled = current.cancelled
        else
            forwardDiagnostics(item.conn)
        end
        current = nil
        record.dispatchMs = clock.now() - applyDone
        record.totalMs = clock.now() - item.queuedAt
        local parsedAfter, checkedAfter = work()
        record.parsedModules = parsedAfter - parsedBefore
        record.checkedModules = checkedAfter - checkedBefore
        if log then
            log(record)
        end
    end

    local function enqueue(conn, item)
        local mine = 0
        for _, queued in ipairs(queue) do
            if queued.conn == conn then
                mine = mine + 1
            end
        end
        if mine >= M.MAX_QUEUED then
            if item.message and item.message.id ~= nil then
                answerError(conn, item.message.id, M.QUEUE_FULL, "too many requests queued")
            end
            return
        end
        item.conn = conn
        item.queuedAt = clock.now()
        queue[#queue + 1] = item
    end

    -- A client's edits change its view at once; the session hears of them when
    -- the client's sync item runs, at most one queued per client.
    local function sync(conn)
        conn.interactive = true
        for _, queued in ipairs(queue) do
            if queued.conn == conn and queued.kind == "sync" then
                return
            end
        end
        enqueue(conn, {kind = "sync"})
    end

    local function cancel(conn, id)
        for index, queued in ipairs(queue) do
            if queued.conn == conn and queued.message and queued.message.id == id then
                table.remove(queue, index)
                server.stats.cancelled = server.stats.cancelled + 1
                answerError(conn, id, M.CANCELLED, "request cancelled")
                return
            end
        end
        if current then
            for index, waiter in ipairs(current.waiters) do
                if waiter.conn == conn and waiter.message.id == id then
                    table.remove(current.waiters, index)
                    server.stats.cancelled = server.stats.cancelled + 1
                    answerError(conn, id, M.CANCELLED, "request cancelled")
                    if #current.waiters == 0 then
                        current.cancelled = true
                    end
                    return
                end
            end
        end
    end

    local function release(conn)
        if conn.closed then
            return
        end
        conn.closed = true
        for index = #queue, 1, -1 do
            if queue[index].conn == conn then
                table.remove(queue, index)
            end
        end
        if current then
            for index = #current.waiters, 1, -1 do
                if current.waiters[index].conn == conn then
                    table.remove(current.waiters, index)
                end
            end
            if #current.waiters == 0 then
                current.cancelled = true
            end
        end
        conn.endpoint.close()
        connections[conn.id] = nil
    end

    local function initialize(conn, message)
        local params = type(message.params) == "table" and message.params or {}
        local named = params.initializationOptions and params.initializationOptions.nuppCompiler
        if named ~= compiler then
            answerError(conn, message.id, M.COMPILER_DIFFERS, "this server runs another compiler")
            return
        end
        local rootUri = params.rootUri
        if type(rootUri) == "string" and fs.canonical(text.uriToPath(rootUri)) ~= canonicalRoot then
            answerError(conn, message.id, M.ROOT_DIFFERS, "this server serves " .. root)
            return
        end
        conn.initialized = true
        conn.endpoint.send({
            jsonrpc = "2.0",
            id = message.id,
            result = {capabilities = capabilities, serverInfo = {name = "nupp-shared-pilot"}},
        })
    end

    local function receive(conn, message)
        if message.malformed then
            conn.endpoint.send({
                jsonrpc = "2.0",
                id = json.NULL,
                error = {code = message.code, message = message.message}
            })
            return
        end
        local method, params = message.method, message.params
        if method == "initialize" then
            initialize(conn, message)
            return
        end
        if not conn.initialized then
            if message.id ~= nil then
                answerError(conn, message.id, -32002, "the server is not initialized")
            end
            return
        end
        if method == "exit" then
            release(conn)
        elseif method == "shutdown" then
            conn.endpoint.send({jsonrpc = "2.0", id = message.id, result = json.NULL})
        elseif method == "$/cancelRequest" then
            if type(params) == "table" and params.id ~= nil then
                cancel(conn, params.id)
            end
        elseif method == "textDocument/didOpen" then
            local doc = params.textDocument
            conn.view[doc.uri] = {text = doc.text, version = doc.version}
            conn.versions[doc.uri] = doc.version
            sync(conn)
        elseif method == "textDocument/didChange" then
            local uri = params.textDocument.uri
            local doc = conn.view[uri]
            for _, change in ipairs(params.contentChanges or {}) do
                if change.text and not change.range and doc then
                    doc.text = change.text
                end
            end
            if doc then
                doc.version = params.textDocument.version
                conn.versions[uri] = math.max(conn.versions[uri] or 0, doc.version or 0)
                sync(conn)
            end
        elseif method == "textDocument/didClose" then
            local uri = params.textDocument.uri
            conn.view[uri] = nil
            if conn.sent[uri] then
                conn.sent[uri] = nil
                conn.endpoint.send({
                    jsonrpc = "2.0",
                    method = "textDocument/publishDiagnostics",
                    params = {uri = uri, diagnostics = json.asarray({})},
                })
            end
            sync(conn)
        elseif message.id ~= nil then
            enqueue(conn, {kind = "request", message = message})
        end
    end

    -- Takes new connections and everything that has arrived, and sends what
    -- is waiting to go. Never blocks.
    function poll()
        net:run(0)
        while true do
            local handle = net:accept(listener)
            if not handle then
                break
            end
            nextConnection = nextConnection + 1
            local conn = {
                id = nextConnection,
                endpoint = endpoint(handle, nil),
                view = {},
                versions = {},
                sent = {},
                interactive = false,
            }
            connections[conn.id] = conn
        end
        for _, id in ipairs(sortedKeys(connections)) do
            local conn = connections[id]
            for _, message in ipairs(conn.endpoint.receive()) do
                if conn.closed then
                    break
                end
                receive(conn, message)
            end
            if not conn.closed then
                local pending = {}
                for _, queued in ipairs(queue) do
                    if queued.conn == conn and queued.message and queued.message.id ~= nil then
                        pending[#pending + 1] = queued.message.id
                    end
                end
                for _, waiter in ipairs(current and current.waiters or {}) do
                    if waiter.conn == conn then
                        pending[#pending + 1] = waiter.message.id
                    end
                end
                for _, id in ipairs(pending) do
                    if conn.endpoint.cancelled(id) then
                        cancel(conn, id)
                    end
                end
                conn.endpoint.flush()
                if conn.endpoint.ended or conn.endpoint.failed then
                    release(conn)
                end
            end
        end
    end

    -- One turn: read what arrived, then do one queued piece of work, or wait up
    -- to `waitMs` for something to arrive. Returns whether it did any work.
    function server.step(waitMs)
        poll()
        local item = take()
        if item then
            process(item)
            poll()

            return true
        end
        net:run(waitMs or 0)

        return false
    end

    -- Reads what `clients` in this process have written without doing any of
    -- it, until `count` items are queued: how a test lines several clients'
    -- requests up at once.
    function server.readUntilQueued(count, clients)
        for _ = 1, 1000 do
            for _, client in ipairs(clients) do
                client.endpoint.flush()
            end
            poll()
            if #queue >= count then
                return
            end
            net:run(1)
        end
        error("the server read " .. #queue .. " of " .. count .. " items")
    end

    -- Drops the retained state, as a cache eviction does; the next request
    -- builds it again from the disk caches.
    function server.evict()
        server.stats.rebuilt = server.stats.rebuilt + 1
        build()
    end

    -- Closes every connection and the listener. `persist` writes what the
    -- graphs worked out to the disk caches first, as a clean shutdown does.
    function server.close(persist)
        if persist then
            for _, inc in pairs(graphs) do
                pcall(inc.persist)
            end
        end
        for _, id in ipairs(sortedKeys(connections)) do
            release(connections[id])
        end
        net:closelistener(listener)
        if options.listen.path then
            os.remove(options.listen.path)
        end
    end

    return server
end

-- The same framing serves both ends, so the clients take it from here.
M.endpoint = endpoint

return M
