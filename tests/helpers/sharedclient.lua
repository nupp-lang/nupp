-- The clients of the sharing pilot's server, and the one-shot answer they
-- are held to. tests/helpers/sharedserver.lua is the server.
local fs = require("nupp.compiler.fs")
local lsp = require("nupp.tools.lsp")
local text = require("nupp.tools.lsp.text")
local json = require("nupp.tools.lsp.wire").json
local net = require("nupp.runtime.provider.nativenet")
local clock = require("nupp.runtime.provider.wallclock")
local served = require("helpers.sharedserver")

local endpoint = served.endpoint

local M = {}

---------------------------------------------------------------------------
-- Clients
---------------------------------------------------------------------------

--- A client connected to `address`, framing as `framing` says: "headers" for
--- an LSP or CLI client, "lines" for an MCP one. `pump` is called while it
--- waits for an answer: the server's `step` when both run in this process, or
--- a wait on the network when the server is another process.
function M.connect(address, framing, pump)
    local request
    if address.path then
        request = assert(net:connectpath(address.path, 5000))
    else
        request = assert(net:connect(address.host, address.port, 5000))
    end
    local handle
    while not handle do
        local why
        handle, why = net:connectpoll(request)
        assert(handle or why == nil, why)
        if not handle then
            pump()
        end
    end
    net:closeconnect(request)
    local self = {endpoint = endpoint(handle, framing), inbox = {}, nextId = 0, pump = pump}

    -- Reads what has arrived into `inbox`.
    function self.poll()
        self.endpoint.flush()
        for _, message in ipairs(self.endpoint.receive()) do
            self.inbox[#self.inbox + 1] = message
        end
        assert(not self.endpoint.failed, self.endpoint.failed)
    end

    function self.notify(method, params)
        self.endpoint.send({jsonrpc = "2.0", method = method, params = params})
    end

    -- Runs `fn`, and writes everything it sends in one write, so the server
    -- reads it all at once.
    function self.together(fn)
        self.endpoint.holding = true
        local results = table.pack(fn())
        self.endpoint.holding = false
        self.endpoint.flush()

        return table.unpack(results, 1, results.n)
    end

    -- Sends a request and returns its id without waiting.
    function self.send(method, params)
        self.nextId = self.nextId + 1
        self.endpoint.send({jsonrpc = "2.0", id = self.nextId, method = method, params = params})

        return self.nextId
    end

    -- The first message in the inbox `accept` takes, removed; waits for it,
    -- for a minute at most, so a message that never comes fails the case
    -- rather than hanging it.
    function self.await(accept)
        local deadline = clock.now() + 60000
        while true do
            self.poll()
            for index, message in ipairs(self.inbox) do
                if accept(message) then
                    return table.remove(self.inbox, index)
                end
            end
            if clock.now() > deadline then
                local seen = {}
                for _, message in ipairs(self.inbox) do
                    seen[#seen + 1] = json.encodevalue(message):sub(1, 200)
                end
                error("no such message within a minute; the inbox holds:\n" .. table.concat(seen, "\n"), 2)
            end
            self.pump()
        end
    end

    -- The answer to request `id`.
    function self.answer(id)
        return self.await(function(message)
            return message.id == id and message.method == nil
        end)
    end

    -- Sends a request and waits for its answer.
    function self.request(method, params)
        return self.answer(self.send(method, params))
    end

    -- The next diagnostics published for `uri`.
    function self.diagnostics(uri)
        return self.await(function(message)
            return message.method == "textDocument/publishDiagnostics" and message.params.uri == uri
        end).params
    end

    -- Initializes as a client of `compiler`, this process's by default.
    function self.initialize(compiler, rootUri)
        return self.request("initialize", {
            rootUri = rootUri,
            initializationOptions = {nuppCompiler = compiler or served.compilerIdentity()},
        })
    end

    function self.close()
        self.endpoint.flush()
        self.endpoint.close()
    end

    return self
end

--- A server for the project in `dir`, in this process, and a function that
--- connects and initializes a client of it. A socket file in `dir` where the
--- platform has them, loopback where it does not. A client waiting for an
--- answer turns the server's loop, as a server process would be turning its own.
function M.inProcess(dir, options)
    options = options or {}
    options.root = dir
    if package.config:sub(1, 1) == "\\" then
        options.listen = {host = "127.0.0.1", port = 0}
    else
        options.listen = {path = dir .. "/server.sock"}
    end
    local server = served.new(options)

    local function pump()
        server.step(1)
    end

    local function connect(framing, compiler)
        local client = M.connect(server.address(), framing, pump)
        local answer = client.initialize(compiler)
        assert(answer.result, answer.error and answer.error.message)

        return client
    end

    return server, connect
end

---------------------------------------------------------------------------
-- The one-shot answer
---------------------------------------------------------------------------

--- What a one-shot command answers: a fresh session over `root`, as `nupp lsp`
--- builds one per invocation, opening `path` with its bytes on disk (or
--- `overlay`, an editor's buffer), then answering `method`. Returns the result
--- and the diagnostics published for the file.
function M.oneShot(root, path, method, params, overlay)
    local emitted = {}
    local session = lsp.newSession(root, function(message)
        emitted[#emitted + 1] = message
    end)
    session.dispatch({jsonrpc = "2.0", id = 1, method = "initialize", params = {}})
    session.dispatch({jsonrpc = "2.0", method = "initialized", params = {}})
    local uri = text.pathToUri(path)
    local source = overlay or fs.readFile(path)
    local diagnostics = nil
    if source then
        session.dispatch({
            jsonrpc = "2.0",
            method = "textDocument/didOpen",
            params = {textDocument = {uri = uri, languageId = "nupp", version = 0, text = source}},
        })
    end
    for index = #emitted, 1, -1 do
        local message = emitted[index]
        if message.method == "textDocument/publishDiagnostics" and message.params.uri == uri then
            diagnostics = message.params.diagnostics
            break
        end
    end
    if method == nil then
        return nil, diagnostics
    end
    session.dispatch({jsonrpc = "2.0", id = 2, method = method, params = params})
    for index = #emitted, 1, -1 do
        if emitted[index].id == 2 then
            return emitted[index].result, diagnostics
        end
    end
    error("the one-shot session did not answer " .. method)
end

-- Encodes a value the way both routes' answers are compared.
function M.canonical(value)
    return json.encodevalue(value)
end

return M
