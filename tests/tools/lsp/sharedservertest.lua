-- The sharing pilot's disposable server, with CLI, LSP and MCP clients at once.
--
-- Server and clients run in this process over a real local socket: every
-- message is framed, written, read and decoded, and the server only ever
-- learns of one through the socket. A client waiting for an answer turns the
-- server's loop, which is what a separate server process would be doing.
local test = require("assert")
local fs = require("nupp.compiler.fs")
local text = require("nupp.tools.lsp.text")
local shared = require("helpers.sharedclient")
local served = require("helpers.sharedserver")
local scratchdir = require("helpers.scratchdir")

local LIB = table.concat(
    {
        "local lib = {}",
        "",
        "--- Double a value.",
        "function lib.double(value: number): number",
        "    return value * 2",
        "end",
        "",
        "return lib",
        "",
    },
    "\n"
)

local MAIN = table.concat({"local lib = require(\"lib\")", "local answer = lib.double(21)", "print(answer)", "",}, "\n")

local function project()
    return scratchdir.holding({["nupp.lua"] = 'return {include = {"."}}\n', ["lib.nupp"] = LIB, ["main.nupp"] = MAIN})
end

local function serve(dir, options)
    return shared.inProcess(dir, options)
end

local function position(path, line, character)
    return {textDocument = {uri = text.pathToUri(path)}, position = {line = line, character = character}}
end

local function same(got, wanted, label)
    test.eq(shared.canonical(got), shared.canonical(wanted), label)
end

local M = {}

-- base-passes: it tests the pilot's server, which lives in tests/
function M.cliLspAndMcpClientsAtOnceGetTheOneShotAnswers()
    local dir = project()
    local main = dir .. "/main.nupp"
    local server, connect = serve(dir)
    local editor = connect("headers")
    local cli = connect("headers")
    local agent = connect("lines")

    -- Everything is written before the server reads any of it.
    editor.notify("textDocument/didOpen", {
        textDocument = {uri = text.pathToUri(main), languageId = "nupp", version = 1, text = MAIN},
    })
    local at = position(main, 1, 19)
    local refs = {
        editor = editor.send("textDocument/references", at),
        cli = cli.send("textDocument/references", at),
        agent = agent.send("textDocument/references", at),
    }
    local artifact = {textDocument = at.textDocument, kind = "bytecode"}
    local artifacts = {cli = cli.send("nupp/artifact", artifact), agent = agent.send("nupp/artifact", artifact)}
    local checks = {
        cli = cli.send("textDocument/diagnostic", {
            textDocument = at.textDocument
        }),
        agent = agent.send("textDocument/diagnostic", {textDocument = at.textDocument}),
    }

    -- The editor's open, three references, two artifacts and two checks.
    server.readUntilQueued(8, {editor, cli, agent})

    local wantedRefs, wantedDiagnostics = shared.oneShot(dir, main, "textDocument/references", at)
    local wantedArtifact = shared.oneShot(dir, main, "nupp/artifact", artifact)
    assert(#wantedRefs == 1, "the one-shot run finds the reference")
    for name, client in pairs({editor = editor, cli = cli, agent = agent}) do
        same(client.answer(refs[name]).result, wantedRefs, name .. " references")
    end
    for name, client in pairs({cli = cli, agent = agent}) do
        local got = client.answer(artifacts[name]).result
        assert(got.available, name .. " gets an artifact")
        test.eq(got.text, wantedArtifact.text, name .. " artifact bytes")
        same(client.answer(checks[name]).result.items, wantedDiagnostics, name .. " diagnostics")
    end
    same(editor.diagnostics(text.pathToUri(main)).diagnostics, wantedDiagnostics, "the editor's published diagnostics")
    assert(server.stats.coalesced >= 2, "equal questions about the same bytes shared one answer")

    editor.close()
    cli.close()
    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- base-passes: it tests the pilot's server, which lives in tests/
function M.aMalformedMessageIsAnsweredAndTheConnectionGoesOn()
    local dir = project()
    local server, connect = serve(dir)
    local agent = connect("lines")
    agent.endpoint.unsent = "{not json\n"
    agent.endpoint.flush()
    local refused = agent.await(function(message)
        return message.error ~= nil
    end)
    test.eq(refused.error.code, -32700, "a line that is not JSON is a parse error")
    local main = dir .. "/main.nupp"
    local answer = agent.request("textDocument/references", position(main, 1, 19))
    test.eq(#answer.result, 1, "and the next request is answered")
    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- A cancellation read while the work runs answers the client that sent it.
-- The work goes on while another client waits on the same answer, and stops
-- once nobody does.
--
-- base-passes: it tests the pilot's server, which lives in tests/
function M.aCancellationStopsOnlyWorkNobodyElseWaitsOn()
    local dir = project()
    local main = dir .. "/main.nupp"
    local server, connect = serve(dir)
    local first = connect("headers")
    local second = connect("lines")
    local at = position(main, 1, 19)

    local firstId = first.send("textDocument/references", at)
    local secondId = second.send("textDocument/references", at)
    local pumped = 0
    server.onPump(function(item)
        pumped = pumped + 1
        if pumped == 1 then
            first.notify("$/cancelRequest", {id = firstId})
        end
    end)
    local firstAnswer = first.answer(firstId)
    assert(
        firstAnswer.error,
        "pumped " .. pumped .. " coalesced " .. server.stats.coalesced .. " " .. shared.canonical(firstAnswer)
    )
    test.eq(firstAnswer.error.code, served.CANCELLED, "the client that cancelled is told so")
    local answer = second.answer(secondId)
    assert(pumped > 0, "the work offered points to read news at")
    same(answer.result, shared.oneShot(dir, main, "textDocument/references", at), "the other client is answered")

    -- Alone, a cancellation stops the work. Fresh state and a declaration whose
    -- users are unchecked, so answering has checks to abandon.
    server.evict()
    test.eq(server.stats.abandoned, 0, "nothing was abandoned while another client waited")
    local declared = position(dir .. "/lib.nupp", 3, 14)
    local asked = false
    local lone = first.send("textDocument/references", declared)
    server.onPump(function(_, answering)
        if answering and not asked then
            asked = true
            first.notify("$/cancelRequest", {id = lone})
        end
    end)
    test.eq(first.answer(lone).error.code, served.CANCELLED, "the lone request is cancelled")
    local before = server.stats.items
    server.onPump(nil)
    same(
        first.request("textDocument/references", at).result,
        shared.oneShot(dir, main, "textDocument/references", at),
        "and the next request is answered in full"
    )
    assert(server.stats.items > before, "by work of its own")
    test.eq(server.stats.abandoned, 1, "the lone request's checks were abandoned")

    -- A request cancelled before it runs is answered without running.
    local queued = first.together(function()
        local id = first.send("textDocument/references", at)
        first.notify("$/cancelRequest", {id = id})

        return id
    end)
    test.eq(first.answer(queued).error.code, served.CANCELLED, "a queued request is cancelled")

    first.close()
    second.close()
    server.close()
    scratchdir.remove(dir)
end

return M
