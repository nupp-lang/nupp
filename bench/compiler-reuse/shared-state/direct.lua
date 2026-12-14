-- The retained route: one process holds one language session and runs the
-- agent loop against it through direct calls, with no transport. Each cycle
-- writes the variant to disk, as the one-shot route does, then tells the
-- session the new text, and asks for diagnostics, references and the bytecode
-- artifact. One JSON line per cycle on stdout.
local json = require("serde.json")
local fs = require("nupp.compiler.fs")
local text = require("nupp.tools.lsp.text")
local clock = require("nupp.runtime.provider.wallclock")

local root = fs.absolute(assert(os.getenv("SCB_ROOT")))
local path = fs.normalize(assert(os.getenv("SCB_FILE")))
local line = assert(tonumber(os.getenv("SCB_LINE")))
local column = assert(tonumber(os.getenv("SCB_COLUMN")))
local cycles = assert(tonumber(os.getenv("SCB_CYCLES")))
local warmup = assert(tonumber(os.getenv("SCB_WARMUP")))
local variants = {}
for index = 0, 1 do
    variants[#variants + 1] = assert(fs.readFile(assert(os.getenv("SCB_VARIANT" .. index))))
end
local mode = assert(os.getenv("SCB_MODE"))
local uri = text.pathToUri(path)

local started = clock.now()
local emitted = {}
local session = require("nupp.tools.lsp").newSession(root, function(message)
    emitted[#emitted + 1] = message
end)
local nextId = 0

local function request(method, params)
    nextId = nextId + 1
    local id = nextId
    session.dispatch({jsonrpc = "2.0", id = id, method = method, params = params})
    for index = #emitted, 1, -1 do
        local message = emitted[index]
        if message.id == id then
            assert(not message.error, message.error and message.error.message)
            return message.result
        end
    end
    error("no answer to " .. method)
end

local function notify(method, params)
    session.dispatch({jsonrpc = "2.0", method = method, params = params})
end

-- The diagnostics the session published for the document since `mark`.
local function published(mark)
    for index = #emitted, mark + 1, -1 do
        local message = emitted[index]
        if message.method == "textDocument/publishDiagnostics" and message.params.uri == uri then
            return message.params.diagnostics
        end
    end
    return nil
end

-- The position as LSP counts it: 0-based, UTF-16 columns. The bench positions
-- are ASCII, so byte columns are the same.
local position = {line = line - 1, character = column - 1}

request("initialize", {})
notify("initialized", {})
local writer = assert(io.open(path, "wb"))
assert(writer:write(variants[1]))
assert(writer:close())
local mark = #emitted
notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = variants[1]}})
assert(published(mark), "no diagnostics on open")
local opened = clock.now()
io.write(json.encodevalue({kind = "open", ms = opened - started}) .. "\n")

local version = 1
for cycle = 1, warmup + cycles do
    local source = variants[1]
    if mode == "body" then
        source = variants[(cycle % 2) + 1]
    end
    local t0 = clock.now()
    local out = assert(io.open(path, "wb"))
    assert(out:write(source))
    assert(out:close())
    version = version + 1
    mark = #emitted
    notify("textDocument/didChange", {
        textDocument = {uri = uri, version = version},
        contentChanges = {{text = source}},
    })
    local diagnostics = assert(published(mark), "no diagnostics after change")
    local t1 = clock.now()
    local references = request("textDocument/references", {
        textDocument = {uri = uri},
        position = position,
        context = {includeDeclaration = false},
    })
    local t2 = clock.now()
    local artifact = request("nupp/artifact", {textDocument = {uri = uri}, kind = "bytecode"})
    local t3 = clock.now()
    local codes = {}
    for _, diagnostic in ipairs(diagnostics) do
        codes[#codes + 1] = tostring(diagnostic.code)
    end
    table.sort(codes)
    io.write(json.encodevalue({
        kind = "cycle",
        cycle = cycle,
        warmup = cycle <= warmup,
        variant = source == variants[1] and 0 or 1,
        checkMs = t1 - t0,
        referencesMs = t2 - t1,
        artifactMs = t3 - t2,
        totalMs = t3 - t0,
        diagnostics = json.asarray(codes),
        references = #references,
        artifactAvailable = artifact.available == true,
        artifactText = artifact.text or json.NULL,
    }) .. "\n")
    io.stdout:flush()
end
local final = assert(io.open(path, "wb"))
assert(final:write(variants[1]))
assert(final:close())
