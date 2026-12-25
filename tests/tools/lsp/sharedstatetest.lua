-- The sharing pilot's correctness gate: every answer the shared server gives
-- after an edit, a change on disk, a cancellation or a restart is the answer a
-- fresh one-shot run gives for the same bytes.
--
-- Each case here keeps one server running across its steps, so what is checked
-- is the retained state, and compares the server's diagnostics, references and
-- bytecode with `sharedserver.oneShot`, a session built fresh over the same
-- files as `nupp lsp` builds one per command. Disk edits are made with no
-- watcher event, as an editor that missed one, or a CLI agent, would leave
-- them.
local test = require("assert")
local fs = require("nupp.compiler.fs")
local text = require("nupp.tools.lsp.text")
local shared = require("helpers.sharedclient")
local served = require("helpers.sharedserver")
local scratchdir = require("helpers.scratchdir")

local SHAPES = table.concat(
    {"module shapes", "", "export record Point", "    x: integer", "    y: integer", "end", "",},
    "\n"
)

local LIB = table.concat(
    {
        "module lib",
        "",
        "local shapes = require(\"shapes\")",
        "",
        "export function double(value: integer): integer",
        "    return value * 2",
        "end",
        "",
        "export function point(): shapes.Point",
        "    return shapes.Point(x = 1, y = 2)",
        "end",
        "",
    },
    "\n"
)

-- Where `double` is declared in LIB, as an LSP position.
local LIB_LINE, LIB_CHARACTER = 4, 16

local MAIN = table.concat(
    {"local lib = require(\"lib\")", "local answer = lib.double(21)", "print(answer + lib.point().x)", "",},
    "\n"
)

local function project(extra)
    local files = {
        ["nupp.lua"] = 'return {include = {"."}}\n',
        ["shapes.nupp"] = SHAPES,
        ["lib.nupp"] = LIB,
        ["main.nupp"] = MAIN
    }
    for name, source in pairs(extra or {}) do
        files[name] = source
    end

    return scratchdir.holding(files)
end

local function write(dir, name, source)
    assert(fs.writeFile(dir .. "/" .. name, source))
end

local function textDocument(path)
    return {uri = text.pathToUri(path)}
end

local function codes(diagnostics)
    local found = {}
    for _, diagnostic in ipairs(diagnostics or {}) do
        found[#found + 1] = tostring(diagnostic.code)
    end
    table.sort(found)

    return table.concat(found, ",")
end

local function same(got, wanted, label)
    test.eq(shared.canonical(got), shared.canonical(wanted), label)
end

-- Asks `client`, which has not opened the file, for the file's diagnostics,
-- the references at `line`/`character` and its bytecode, and holds each to a
-- fresh run over the disk. Returns the diagnostics. Bytecode stands for every
-- artifact: the image is written from the same lowering, and what a module
-- generates is decided by the instructions the listing spells out in full.
local function agrees(dir, client, name, line, character, label)
    local path = dir .. "/" .. name
    local document = textDocument(path)
    local diagnostics = client.request("textDocument/diagnostic", {textDocument = document}).result.items
    if line then
        local at = {textDocument = document, position = {line = line, character = character}}
        same(
            client.request("textDocument/references", at).result,
            shared.oneShot(dir, path, "textDocument/references", at),
            label .. ": references"
        )
    end
    local artifact = {textDocument = document, kind = "bytecode"}
    local got = client.request("nupp/artifact", artifact).result
    -- The fresh session publishes diagnostics when it opens the file, before it lowers
    -- anything.
    local wanted, fresh = shared.oneShot(dir, path, "nupp/artifact", artifact)
    same(diagnostics, fresh, label .. ": diagnostics")
    test.eq(got.available, wanted.available, label .. ": whether there is bytecode")
    test.eq(got.text, wanted.text, label .. ": the bytecode")

    return diagnostics
end

local M = {}

function M.bodyAndInterfaceEditsAndARevertMatchAFreshRun()
    local dir = project()
    local server, connect = shared.inProcess(dir)
    local agent = connect("lines")
    test.eq(codes(agrees(dir, agent, "main.nupp", 1, 19, "first")), "", "the project checks")
    agrees(dir, agent, "lib.nupp", LIB_LINE, LIB_CHARACTER, "lib first")

    -- A body edit changes the dependency's bytecode and nothing a reader sees.
    write(dir, "lib.nupp", (LIB:gsub("value %* 2", "value * 3")))
    agrees(dir, agent, "lib.nupp", LIB_LINE, LIB_CHARACTER, "lib after a body edit")
    agrees(dir, agent, "main.nupp", 1, 19, "main after a body edit")

    -- An interface edit two modules down: the field main reads is gone.
    write(dir, "shapes.nupp", (SHAPES:gsub("    x: integer", "    z: integer")))
    write(dir, "lib.nupp", (LIB:gsub("x = 1", "z = 1")))
    local broken = agrees(dir, agent, "main.nupp", 1, 19, "main after an interface edit")
    assert(codes(broken):find("NUPP2004", 1, true), "the stale field is reported: " .. codes(broken))
    local clean = require("helpers.incli")
    local _, out = clean.run({"check", "--json", "main.nupp"}, {cwd = dir})
    local checked = require("testjson").decode(out)
    test.eq(codes(checked.diagnostics), codes(broken), "a check of the files says the same")

    -- And back.
    write(dir, "shapes.nupp", SHAPES)
    write(dir, "lib.nupp", LIB)
    test.eq(codes(agrees(dir, agent, "main.nupp", 1, 19, "main after the revert")), "", "the revert checks again")
    assert(server.stats.reconciles > 0, "each request compared the disk")

    agent.close()
    server.close()
    scratchdir.remove(dir)
end

function M.addedDeletedAndRenamedFilesMatchAFreshRun()
    local dir = project({["user.nupp"] = 'local extra = require("extra")\nprint(extra.value)\n'})
    local server, connect = shared.inProcess(dir)
    local cli = connect("headers")
    assert(codes(agrees(dir, cli, "user.nupp", nil, nil, "missing")) ~= "", "a missing module is reported")

    write(dir, "extra.nupp", "local extra = {}\nextra.value = 1\nreturn extra\n")
    test.eq(codes(agrees(dir, cli, "user.nupp", nil, nil, "added")), "", "an added file is found")

    -- A rename is a delete and an add.
    write(dir, "other.nupp", assert(fs.readFile(dir .. "/extra.nupp")))
    os.remove(dir .. "/extra.nupp")
    assert(codes(agrees(dir, cli, "user.nupp", nil, nil, "renamed")) ~= "", "a renamed-away module is missing")

    write(dir, "user.nupp", 'local extra = require("other")\nprint(extra.value)\n')
    test.eq(codes(agrees(dir, cli, "user.nupp", nil, nil, "followed")), "", "and found by its new name")

    os.remove(dir .. "/other.nupp")
    assert(codes(agrees(dir, cli, "user.nupp", nil, nil, "deleted")) ~= "", "a deleted module is missing")

    cli.close()
    server.close()
    scratchdir.remove(dir)
end

function M.retiredEditorBuffersNeverSupplyModules()
    local dir = project({["user.nupp"] = 'local outside = require("outside")\nprint(outside.value + 1)\n'})
    local server, connect = shared.inProcess(dir)
    local cli = connect("headers")
    local path = dir .. "/outside.d.nupp"
    local uri = text.pathToUri(path)
    local source = "return {value = 1}\n"
    write(dir, "outside.d.nupp", source)
    cli.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = source}})
    local problem = cli.diagnostics(uri).diagnostics[1]
    test.eq(problem.code, "NUPP1002")
    assert(problem.message:find("outside.nupp", 1, true), problem.message)
    assert(codes(agrees(dir, cli, "user.nupp", nil, nil, "missing")) ~= "", "a retired file cannot satisfy require")

    local declared = "return {value = 1}\n"
    write(dir, "outside.nupp", declared)
    test.eq(codes(agrees(dir, cli, "user.nupp", nil, nil, "added")), "", "an added module is found")
    write(dir, "outside.nupp", (declared:gsub("1", '"bad"')))
    assert(codes(agrees(dir, cli, "user.nupp", nil, nil, "edited")) ~= "", "an edited one is read again")
    os.remove(dir .. "/outside.nupp")
    assert(codes(agrees(dir, cli, "user.nupp", nil, nil, "deleted")) ~= "", "a deleted one is missing")

    cli.close()
    server.close()
    scratchdir.remove(dir)
end

local COLORS = table.concat(
    {
        'local type Color = "red" | "green" | "blue"',
        "",
        "local function name(color: Color): string",
        '   if color == "red" then',
        '      return "red"',
        "   end",
        '   return "other"',
        "end",
        "",
        "return name",
        "",
    },
    "\n"
)

function M.manifestAndExternalInputChangesMatchAFreshRun()
    local dir = project({
        ["colors.nupp"] = COLORS,
        ["api.h"] = "int shared_header_value(void);\n",
        [
            "header.nupp"
        ] = table.concat(
            {
                "local api = cheader(\"api.h\")",
                "local function value(): integer return api.shared_header_value() end",
                "return value",
                "",
            },
            "\n"
        ),
    })
    local server, connect = shared.inProcess(dir)
    local agent = connect("lines")
    local before = codes(agrees(dir, agent, "colors.nupp", nil, nil, "default lints"))

    write(dir, "nupp.lua", 'return {include = {"."}, lints = {exhaustiveness = "off"}}\n')
    local after = codes(agrees(dir, agent, "colors.nupp", nil, nil, "lint turned off"))
    assert(before ~= after, "the manifest's lint level reaches the answer: " .. before .. " / " .. after)

    test.eq(codes(agrees(dir, agent, "header.nupp", nil, nil, "header")), "", "the header declares the call")
    write(dir, "api.h", "int another_header_value(void);\n")
    assert(
        codes(agrees(dir, agent, "header.nupp", nil, nil, "header edited")) ~= "",
        "a removed C function is reported"
    )

    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- Two editors with different unsaved text in one file, and an agent reading
-- the disk between them: each sees its own bytes and nobody else's.
--
-- base-passes: it tests the pilot's server, which lives in tests/
function M.twoConflictingEditorOverlaysEachMatchAFreshRun()
    local dir = project()
    local main = dir .. "/main.nupp"
    local uri = text.pathToUri(main)
    local server, connect = shared.inProcess(dir)
    local left = connect("headers")
    local right = connect("headers")
    local agent = connect("lines")
    local broken = MAIN:gsub("lib%.double%(21%)", "lib.double(\"21\")")
    local renamed = MAIN:gsub("local answer", "local result"):gsub("answer %+", "result +")

    left.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = broken}})
    right.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = renamed}})
    local at = {textDocument = {uri = uri}, position = {line = 1, character = 7}}
    local leftRefs = left.send("textDocument/references", at)
    local rightRefs = right.send("textDocument/references", at)
    server.readUntilQueued(4, {left, right})

    local leftExpectedRefs, leftWanted = shared.oneShot(dir, main, "textDocument/references", at, broken)
    local rightExpectedRefs, rightWanted = shared.oneShot(dir, main, "textDocument/references", at, renamed)
    assert(codes(leftWanted) ~= "", "the left buffer has an error")
    test.eq(codes(rightWanted), "", "the right one does not")
    same(left.diagnostics(uri).diagnostics, leftWanted, "the left editor sees its own errors")
    same(right.diagnostics(uri).diagnostics, rightWanted, "the right editor sees its own")
    same(left.answer(leftRefs).result, leftExpectedRefs, "left references are over its own text")
    same(right.answer(rightRefs).result, rightExpectedRefs, "right references are over its own text")
    test.eq(codes(agrees(dir, agent, "main.nupp", 1, 19, "the disk")), "", "the agent sees the saved file")

    -- An edit in one buffer moves only that editor.
    left.notify("textDocument/didChange", {textDocument = {uri = uri, version = 2}, contentChanges = {{text = MAIN}},})
    same(left.diagnostics(uri).diagnostics, select(2, shared.oneShot(dir, main)), "the left editor is clean again")
    same(
        right.request("textDocument/references", at).result,
        shared.oneShot(dir, main, "textDocument/references", at, renamed),
        "the right editor still answers over its own text"
    )

    left.close()
    right.close()
    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- CLI, LSP and MCP asking about one file at once, while the editor's buffer
-- differs from the disk: the editor is answered over its buffer, the other
-- two over the disk, and only the two disk questions share an answer.
--
-- base-passes: it tests the pilot's server, which lives in tests/
function M.simultaneousClientsWithAnUnsavedBufferMatchAFreshRun()
    local dir = project()
    local main = dir .. "/main.nupp"
    local uri = text.pathToUri(main)
    local server, connect = shared.inProcess(dir)
    local editor = connect("headers")
    local cli = connect("headers")
    local agent = connect("lines")
    local buffer = "\n" .. MAIN
    editor.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = buffer}})
    local onDisk = {textDocument = {uri = uri}, position = {line = 1, character = 19}}
    local inBuffer = {textDocument = {uri = uri}, position = {line = 2, character = 19}}
    local ids = {
        editor = editor.send("textDocument/references", inBuffer),
        cli = cli.send("textDocument/references", onDisk),
        agent = agent.send("textDocument/references", onDisk),
    }
    server.readUntilQueued(4, {editor, cli, agent})
    local coalesced = server.stats.coalesced
    same(
        editor.answer(ids.editor).result,
        shared.oneShot(dir, main, "textDocument/references", inBuffer, buffer),
        "the editor is answered over its buffer"
    )
    local wanted = shared.oneShot(dir, main, "textDocument/references", onDisk)
    same(cli.answer(ids.cli).result, wanted, "the CLI over the disk")
    same(agent.answer(ids.agent).result, wanted, "the agent over the disk")
    test.eq(server.stats.coalesced - coalesced, 1, "the two disk questions shared one answer")

    editor.close()
    cli.close()
    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- Asking again about an unchanged file lowers nothing; an edit to it, or to
-- an interface it reads, lowers it again.
function M.anArtifactIsLoweredAgainOnlyWhenItsCheckChanges()
    local inspect = require("nupp.compiler.vm.coreinspect")
    local original = inspect.inspect
    local lowered = 0
    inspect.inspect = function(...)
        lowered = lowered + 1

        return original(...)
    end
    local dir = project()
    local ok, problem = pcall(function()
        local server, connect = shared.inProcess(dir)
        local agent = connect("lines")
        local artifact = {textDocument = textDocument(dir .. "/lib.nupp"), kind = "bytecode"}
        local first = agent.request("nupp/artifact", artifact).result
        test.eq(lowered, 1, "the first request lowers the file")
        test.eq(agent.request("nupp/artifact", artifact).result.text, first.text, "the same bytecode again")
        test.eq(lowered, 1, "without lowering it again")

        local function relowered(label)
            local before = lowered
            local got = agent.request("nupp/artifact", artifact).result
            test.eq(lowered, before + 1, label .. ": lowered once more")
            local wanted = shared.oneShot(dir, dir .. "/lib.nupp", "nupp/artifact", artifact)
            test.eq(got.text, wanted.text, label .. ": the bytecode of a fresh run")
        end

        write(dir, "lib.nupp", (LIB:gsub("value %* 2", "value * 3")))
        relowered("after a body edit")
        write(dir, "shapes.nupp", (SHAPES:gsub("    y: integer", "    y: integer\n    w: integer")))
        relowered("after an interface it reads changed")
        agent.close()
        server.close()
    end)
    inspect.inspect = original
    scratchdir.remove(dir)
    assert(ok, problem)
end

-- An editor with an unsaved dependency asks for a file's bytecode, saves the
-- dependency and asks again: the listing reads the disk, so it changes with the
-- save although the check, which read the buffer, does not.
--
-- base-passes: the base keeps no artifact, so none goes stale there
function M.aSavedDependencyReachesAnArtifactAskedForBeforeTheSave()
    local dir = project()
    local server, connect = shared.inProcess(dir)
    local editor = connect("headers")
    local shapes = text.pathToUri(dir .. "/shapes.nupp")
    local buffer = SHAPES:gsub("    x: integer", "    w: integer = 0\n    x: integer")
    local artifact = {textDocument = textDocument(dir .. "/lib.nupp"), kind = "bytecode"}

    editor.notify("textDocument/didOpen", {
        textDocument = {uri = shapes, languageId = "nupp", version = 1, text = buffer}
    })
    editor.notify("textDocument/didOpen", {
        textDocument = {uri = artifact.textDocument.uri, languageId = "nupp", version = 1, text = LIB}
    })
    local before = editor.request("nupp/artifact", artifact).result
    write(dir, "shapes.nupp", buffer)
    local after = editor.request("nupp/artifact", artifact).result
    local wanted = shared.oneShot(dir, dir .. "/lib.nupp", "nupp/artifact", artifact)
    assert(before.text ~= wanted.text, "the save changes the bytecode")
    test.eq(after.text, wanted.text, "and the next answer has it")

    editor.close()
    server.close()
    scratchdir.remove(dir)
end

-- A check abandoned halfway leaves nothing half-recorded behind it. The request
-- is about a declaration whose users the edit made stale, so those are checked
-- while it is answered, which is the only work a cancellation may abandon.
--
-- base-passes: it tests the pilot's server, which lives in tests/
function M.aCancellationDuringAnInterfaceRecheckLeavesFreshAnswers()
    local dir = project()
    local main = dir .. "/main.nupp"
    local server, connect = shared.inProcess(dir)
    local agent = connect("lines")
    agrees(dir, agent, "main.nupp", 1, 19, "warm")
    -- Asked last, so it alone is open and rechecked before the request runs.
    agrees(dir, agent, "shapes.nupp", 2, 14, "warm")
    write(dir, "shapes.nupp", (SHAPES:gsub("    x: integer", "    z: integer")))
    local at = {textDocument = textDocument(dir .. "/shapes.nupp"), position = {line = 2, character = 14}}
    local asked = false
    local id = agent.send("textDocument/references", at)
    server.onPump(function(_, answering)
        if answering and not asked then
            asked = true
            agent.notify("$/cancelRequest", {id = id})
        end
    end)
    test.eq(agent.answer(id).error.code, served.CANCELLED, "the recheck is cancelled")
    server.onPump(nil)
    test.eq(server.stats.abandoned, 1, "and a check was abandoned for it")
    assert(codes(agrees(dir, agent, "main.nupp", 1, 19, "after the cancellation")):find("NUPP2004", 1, true))

    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- An editor whose dependency changed on disk with no watcher event is sent
-- the new diagnostics with its next answer.
function M.aMissedWatcherEventStillReachesTheEditor()
    local dir = project()
    local main = dir .. "/main.nupp"
    local uri = text.pathToUri(main)
    local server, connect = shared.inProcess(dir)
    local editor = connect("headers")
    editor.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = MAIN}})
    test.eq(codes(editor.diagnostics(uri).diagnostics), "", "the file checks")
    write(dir, "shapes.nupp", (SHAPES:gsub("    x: integer", "    z: integer")))
    editor.request("textDocument/documentSymbol", {textDocument = {uri = uri}})
    local published = editor.diagnostics(uri).diagnostics
    same(published, select(2, shared.oneShot(dir, main, nil, nil, MAIN)), "the editor's file is rechecked")
    assert(codes(published):find("NUPP2004", 1, true), "and reports the stale field")

    editor.close()
    server.close()
    scratchdir.remove(dir)
end

-- Retained state dropped, and the disk caches under it deleted: answers are
-- rebuilt, not lost or stale.
--
-- base-passes: it tests the pilot's server, which lives in tests/
function M.evictionsMatchAFreshRun()
    local dir = project()
    local server, connect = shared.inProcess(dir)
    local agent = connect("lines")
    agrees(dir, agent, "main.nupp", 1, 19, "warm")
    server.evict()
    agrees(dir, agent, "main.nupp", 1, 19, "after the server drops its state")
    write(dir, "lib.nupp", (LIB:gsub("value %* 2", "value * 3")))
    if fs.exists(dir .. "/build") then
        scratchdir.remove(dir .. "/build")
    end
    agrees(dir, agent, "lib.nupp", LIB_LINE, LIB_CHARACTER, "after the disk caches are deleted")
    server.evict()
    agrees(dir, agent, "main.nupp", 1, 19, "after a rebuild with no disk caches")
    test.eq(server.stats.rebuilt, 2, "two rebuilds")

    agent.close()
    server.close()
    scratchdir.remove(dir)
end

-- A client of another compiler is refused; an editor that leaves takes its
-- buffer with it; a restarted server answers as the first one did.
--
-- base-passes: it tests the pilot's server, which lives in tests/
function M.compilerReplacementAndRestartsMatchAFreshRun()
    local dir = project()
    local main = dir .. "/main.nupp"
    local uri = text.pathToUri(main)
    local server, connect = shared.inProcess(dir)
    local stranger = shared.connect(server.address(), "headers", function()
        server.step(1)
    end)
    test.eq(stranger.initialize("another compiler").error.code, served.COMPILER_DIFFERS, "another compiler is refused")
    stranger.close()

    local editor = connect("headers")
    local buffer = MAIN:gsub("lib%.double%(21%)", "lib.double(\"21\")")
    editor.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = buffer}})
    assert(codes(editor.diagnostics(uri).diagnostics) ~= "", "the editor's buffer has an error")
    editor.notify("exit")
    editor.close()

    local agent = connect("lines")
    test.eq(codes(agrees(dir, agent, "main.nupp", 1, 19, "after the editor left")), "", "the agent sees the disk")
    local again = connect("headers")
    again.notify("textDocument/didOpen", {textDocument = {uri = uri, languageId = "nupp", version = 1, text = MAIN}})
    same(again.diagnostics(uri).diagnostics, select(2, shared.oneShot(dir, main)), "a reconnected editor is fresh")
    again.close()
    agent.close()
    server.close(true)

    local restarted, reconnect = shared.inProcess(dir, {compiler = "the replacement"})
    local late = shared.connect(restarted.address(), "headers", function()
        restarted.step(1)
    end)
    test.eq(late.initialize().error.code, served.COMPILER_DIFFERS, "the old compiler's client is refused by the new")
    late.close()
    local client = reconnect("lines", "the replacement")
    agrees(dir, client, "main.nupp", 1, 19, "after the restart")
    client.close()
    restarted.close()
    scratchdir.remove(dir)
end

return M
