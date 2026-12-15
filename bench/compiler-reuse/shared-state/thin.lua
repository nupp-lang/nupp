-- A CLI command as a thin client of the sharing pilot's server: one process
-- per command, which connects to SCS_SOCKET, asks one question about SCB_FILE
-- and prints the answer as one JSON line. The process start is what a
-- command-line agent pays for each command on top of the server's work.
--
-- SCS_OP is `diagnostic`, `references` (at SCB_LINE and SCB_COLUMN, 1-based)
-- or `artifact`. SCS_COMPILER is the server's compiler identity, which the
-- harness works out once: working it out here would cost the command a
-- second, where a launcher would know which toolchain it is.
local net = require("nupp.runtime.provider.nativenet")
local json = require("serde.json")
local text = require("nupp.tools.lsp.text")
local fs = require("nupp.compiler.fs")

local request = assert(net:connectpath(assert(os.getenv("SCS_SOCKET")), 5000))
local handle
repeat
    local why
    handle, why = net:connectpoll(request)
    assert(handle or why == nil, why)
    if not handle then
        net:run(5)
    end
until handle
net:closeconnect(request)

local unsent = ""

local function send(message)
    unsent = unsent .. json.encodevalue(message) .. "\n"
end

local buffered = ""

-- The answer to request `id`, waiting for it.
local function answer(id)
    while true do
        if #unsent > 0 then
            local wrote = assert(net:write(handle, unsent))
            unsent = unsent:sub(wrote + 1)
        end
        local at = buffered:find("\n", 1, true)
        while at do
            local message = json.decodevalue(buffered:sub(1, at - 1), json.NULL)
            buffered = buffered:sub(at + 1)
            if type(message) == "table" and message.id == id then
                return message
            end
            at = buffered:find("\n", 1, true)
        end
        local chunk = assert(net:read(handle, 65536))
        if chunk == "" then
            assert(not net:ended(handle), "the server closed the connection")
            net:run(5)
        end
        buffered = buffered .. chunk
    end
end

send({
    jsonrpc = "2.0",
    id = 1,
    method = "initialize",
    params = {initializationOptions = {nuppCompiler = assert(os.getenv("SCS_COMPILER"))}},
})
local initialized = answer(1)
assert(initialized.result, initialized.error and initialized.error.message)

local document = {uri = text.pathToUri(fs.absolute(assert(os.getenv("SCB_FILE"))))}
local op = assert(os.getenv("SCS_OP"))
if op == "diagnostic" then
    send({jsonrpc = "2.0", id = 2, method = "textDocument/diagnostic", params = {textDocument = document}})
elseif op == "references" then
    send({
        jsonrpc = "2.0",
        id = 2,
        method = "textDocument/references",
        params = {
            textDocument = document,
            position = {line = tonumber(os.getenv("SCB_LINE")) - 1, character = tonumber(os.getenv("SCB_COLUMN")) - 1},
            context = {includeDeclaration = false},
        },
    })
else
    send({jsonrpc = "2.0", id = 2, method = "nupp/artifact", params = {textDocument = document, kind = "bytecode"}})
end
local answered = answer(2)
assert(answered.result, answered.error and answered.error.message)
io.write(json.encodevalue(answered.result), "\n")
net:closestream(handle)
