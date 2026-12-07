-- An LSP session over framed bytes, served in this process.
--
-- `nupp lsp serve` is `nupp.tools.lsp.run`: a relay child reads stdin, the
-- transport cuts what it relays into messages, and one session answers them in
-- order, writing each answer as a frame on stdout. `serve` is that loop over
-- bytes the test already has, without the server process or its relay: the
-- same transport, the same session, the same encoder and framing, so the
-- output is the bytes the server would have written.
--
-- `segments` is a list of byte strings and functions. Each string is fed to the
-- transport whole, as a burst a client wrote before the server read it, and
-- every message it completes is answered before the next segment; a function
-- runs between two segments, when everything ahead of it has been answered.
-- What a long request would read mid-answer is the rest of its own segment,
-- which the transport already holds.
local lsp = require("nupp.tools.lsp")
local transport = require("nupp.tools.lsp.transport")
local json = require("nupp.tools.lsp.wire").json

local M = {}

--- Serves `segments` over `rootDir` and returns what the server wrote to
--- stdout, the status `lsp serve` would exit with, and what it wrote to stderr.
--- `options.cwd` is the directory the server is started from, as `cd DIR &&
--- nupp lsp serve ROOT`; it needs the runner's `chdir` host call.
function M.serve(rootDir, segments, options)
    local cwd = options and options.cwd or nil
    local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if cwd and (type(calls) ~= "table" or calls.chdir == nil or rawget(_G, "__NUPP_TEST_CAPTURE") ~= nil) then
        -- This process cannot change its directory (Windows has no `chdir`
        -- host call; a shared-lane worker shares its directory), so the server
        -- starts there as a process, on the bytes alone.
        local input = {}
        for _, segment in ipairs(segments) do
            assert(type(segment) == "string", "a server started as a process takes bytes, not steps")
            input[#input + 1] = segment
        end
        local infile, outfile, errfile = os.tmpname(), os.tmpname(), os.tmpname()
        local file = assert(io.open(infile, "wb"))
        file:write(table.concat(input))
        file:close()
        local status = os.execute(
            (
                "cd '%s' && %s lsp serve '%s' < '%s' > '%s' 2>'%s'"
            ):format(cwd, require("helpers.nuppcommand").command, rootDir, infile, outfile, errfile)
        )

        local function slurp(path)
            local handle = assert(io.open(path, "rb"))
            local text = handle:read("*a")
            handle:close()
            os.remove(path)

            return text
        end

        os.remove(infile)

        return slurp(outfile), (status == 0 or status == true) and 0 or 1, slurp(errfile)
    end
    if cwd then
        local before = assert(require("io.internal.path").cwd()):tostring()
        local fs = require("nupp.compiler.fs")
        assert(calls.chdir(cwd) == 0, "cannot enter " .. cwd)
        fs.forgetWorkingDirectory()
        local ok, out, code, err = pcall(M.serve, rootDir, segments)
        calls.chdir(before)
        fs.forgetWorkingDirectory()
        if not ok then
            error(out, 0)
        end
        return out, code, err
    end
    local frames = transport.new()
    local out, err = {}, {}

    local function send(message)
        local body = json.encodevalue(message)
        out[#out + 1] = "Content-Length: " .. #body .. "\r\n\r\n" .. body
    end

    local host
    host = {
        currentId = nil,
        cancellation = {},
        pump = function()
        end,
        cancelled = function()
            return host.currentId ~= nil and frames.isCancelled(host.currentId)
        end,
        cancel = frames.cancel,
        isCancelled = frames.isCancelled,
        clearCancelled = frames.clearCancelled,
        documentVersion = frames.documentVersion,
    }

    local stderr = io.stderr
    local sink = {}
    function sink:write(...)
        for index = 1, select("#", ...) do
            err[#err + 1] = tostring((select(index, ...)))
        end
        return self
    end

    function sink:flush()
        return self
    end

    io.stderr = sink

    local ok, problem = pcall(function()
        local session = lsp.newSession(rootDir, send, host)
        local broken = nil
        for _, segment in ipairs(segments) do
            if not session.running() or broken then
                break
            end
            if type(segment) == "function" then
                segment()
            else
                broken = frames.feed(segment)
                while session.running() and not broken and frames.pending() do
                    local message = frames.take()
                    if message.malformed then
                        send({
                            jsonrpc = "2.0",
                            id = json.NULL,
                            error = {code = message.code, message = message.message}
                        })
                    else
                        host.currentId = message.id
                        session.dispatch(message)
                        host.currentId = nil
                    end
                end
            end
        end
        if broken then
            err[#err + 1] = "nupp-lsp: " .. broken .. "\n"
            return 1
        end

        return session.exitCode()
    end)
    io.stderr = stderr
    if not ok then
        error(problem, 0)
    end

    return table.concat(out), problem, table.concat(err)
end

return M
