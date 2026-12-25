-- The compiler matches a changed module's functions to their running
-- definitions. Exercise that session directly, run watched programs in this
-- process through the watching run the command opens, and run the watch
-- command in a child compiler.

local testAssert = require("assert")
local fs = require("nupp.compiler.fs")
local hotSession = require("nupp.tools.hotsession")
local compiler = require("nupp.compiler.vm.corechunk")

local M = {}

function M.thePublicReloadNamespaceKeepsItsCanonicalTypedPollResult()
    local parser = require("nupp.compiler.syntax.parser")
    local checker = require("helpers.fragment")
    local environment = require("nupp.compiler.project.env").new(".")
    local parsed = parser.parse(
        [[
local generation: integer = debug.reload.generation()
local outcome: debug.reload.ReloadPoll = debug.reload.poll()
local kind: string = outcome.kind
local previous: integer? = outcome.basegeneration
assert(previous == nil or previous >= 0)
assert(generation >= 0 and kind ~= "")
]],
        "canonicalreload.nupp"
    )
    testAssert.eq(#parsed.errors, 0)
    local diagnostics = checker.check(parsed, "canonicalreload.nupp", environment)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
end

function M.nativeManifestKeepsLexicalCaptureSlotsAcrossBodyEdits()
    local function compile(expression, before)
        local text = [[
module watched
local left: integer = 3
local right: integer = 7
export function outer(): integer
    %s
    local function inner(): integer
        return %s
    end
    return inner()
end
export function sibling(): integer
    return 40
end
]]
        local built, problem = compiler.compileWatched(text:format(before, expression), "watched.nupp")
        assert(built, problem)
        local functions = {}
        for _, fn in ipairs(built.manifest.functions) do
            functions[fn.key] = fn
        end

        return functions
    end

    local original = compile("(left - right) as integer", "")
    local edited = compile("(right - left) as integer", "local added = function(): integer return 1 end")
    for _, key in ipairs({"outer", "outer/inner"}) do
        local a, b = original[key], edited[key]
        testAssert.eq(#a.captures, 2, key)
        testAssert.eq(#b.captures, 2, key)
        for slot, capture in ipairs(a.captures) do
            testAssert.eq(b.captures[slot], capture, key .. " capture slot")
        end
        testAssert.eq(b.signature, a.signature, key .. " call signature")
    end
    assert(edited["outer/inner"].implementation ~= original["outer/inner"].implementation)
    assert(edited.sibling.index ~= original.sibling.index)
    testAssert.eq(edited.sibling.implementation, original.sibling.implementation, "unchanged sibling")
    testAssert.eq(edited[""].implementation, original[""].implementation, "unchanged initializer")
end

local function makeDirectory(path)
    if path == "" or fs.exists(path) then
        return
    end
    makeDirectory(path:match("^(.*)/[^/]*$") or "")
    assert(fs.mkdir(path), "cannot create " .. path)
end

-- The projects a case made, which the end of this file removes.
local projects = {}

local function temporaryProject(files)
    local dir = os.tmpname()
    os.remove(dir)
    makeDirectory(dir)
    projects[#projects + 1] = dir
    for name, source in pairs(files) do
        makeDirectory((dir .. "/" .. name):match("^(.*)/"))
        local handle = assert(io.open(dir .. "/" .. name, "wb"))
        handle:write(source)
        handle:close()
    end

    return dir
end

local function write(path, source)
    local handle = assert(io.open(path, "wb"))
    handle:write(source)
    handle:close()
end

local function readFile(path)
    local handle = assert(io.open(path, "rb"))
    local text = handle:read("*a")
    handle:close()

    return text
end

-- A session over the project in `dir` that lowers as the watch command does:
-- the first module it is asked for is the entry. The core compiler checks
-- against the session's project until the case ends (see the end of this file).
local function newSession(dir)
    local entry = nil
    local session = hotSession.new(dir, {cache = false}, function(file, module, pinLibraries)
        entry = entry or file
        local isEntry = file == entry

        return compiler.compileWatched(
            readFile(file),
            file,
            "@" .. file,
            isEntry and "main" or module,
            isEntry,
            pinLibraries
        )
    end)
    compiler.useEnvironment(session.inc.env)

    return session
end

function M.directCallRestartsWhenAnUnchangedCalleeLosesItsEscapeGuarantee()
    local function source(store, callBody)
        return (
            [[
local held: {[string]: integer}? = nil

local function inspect(value: {[string]: integer}): integer
    %s
    local previous = held
    if previous then
        return previous.value or 0
    end
    return value.value or 0
end

local function read(value: {[string]: integer}): integer
    return inspect(value)
end

local function call(value: {[string]: integer}): integer
    %s
end

return call
]]
        ):format(store, callBody or "return read(value)")
    end

    local dir = temporaryProject({["main.nupp"] = source("")})
    local path = dir .. "/main.nupp"
    local session = newSession(dir)
    local initial = session:initial({path})
    testAssert.eq(initial.kind, "initial", initial.diagnostics and initial.diagnostics[1].msg)
    local manifest = initial.entryManifest
    session:loaded(manifest.module, initial.generation, manifest)
    local previous = assert(manifest.escapeAssumptions.read, "the caller must have a direct escape proof")
    testAssert.eq(previous.summary.escape.retains, 0)

    write(path, source("", "return read ~= nil and (value.value or 1) or 0"))
    session:diskChanged(path, 2)
    local edited = session:prepare({path})
    testAssert.eq(edited.kind, "prepared", edited.diagnostics and edited.diagnostics[1].msg)
    session:committed(edited.generation)
    local retained = session.running[manifest.module].escapeAssumptions.read
    assert(retained == previous, "an earlier caller body keeps its escape proof")

    write(path, source("held = value"))
    session:diskChanged(path, 3)
    local changed = session:initial({path})
    testAssert.eq(changed.kind, "initial", changed.diagnostics and changed.diagnostics[1].msg)
    local replacement = assert(changed.entryManifest.escapeAssumptions.read)
    testAssert.eq(replacement.implementation, previous.implementation, "read still calls the same definition")
    testAssert.eq(replacement.summary.escape.retains, 1, "the checked caller sees the new retention")

    local rejected = session:prepare({path})
    testAssert.eq(rejected.kind, "restart-required")
    testAssert.eq(rejected.reason.kind, "call-escape", rejected.diagnostics[1].msg)
    testAssert.eq(session.generation, edited.generation)
    testAssert.eq(session.running[manifest.module].escapeAssumptions.read.summary.escape.retains, 0)
end

local function loadedCompilerSession(dir, path)
    local session = newSession(dir)
    local initialBuild = session:initial({path})
    if initialBuild.kind ~= "initial" then
        local messages = {}
        for _, diagnostic in ipairs(initialBuild.diagnostics or {}) do
            messages[#messages + 1] = tostring(diagnostic.code) .. ": " .. tostring(diagnostic.msg)
        end
        error("initial hot build failed: " .. table.concat(messages, "; "), 2)
    end
    session:loaded(initialBuild.entryManifest.module, 1, initialBuild.entryManifest)

    return session
end

-- Watching runs a case opened, which the end of this file closes.
local opened = {}

-- Where this process was before a case entered a project, and what `PWD` said.
local left = nil

-- A watching run's project is the working directory, as the command's is. Enter
-- `dir` where this process can; elsewhere the run opens in the directory the
-- suite started in, which costs it that project's cache and nothing else.
local function enter(dir)
    local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if not (calls and calls.chdir and calls.setenv) or rawget(_G, "__NUPP_TEST_CAPTURE") ~= nil then
        return false
    end
    left = left or {directory = fs.absolute("."), pwd = os.getenv("PWD") or false}
    assert(calls.chdir(dir) == 0, "cannot enter " .. dir)
    calls.setenv("PWD", dir, 1)
    fs.forgetWorkingDirectory()

    return true
end

local function leave()
    if left == nil then
        return
    end
    local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    calls.chdir(left.directory)
    if left.pwd then
        calls.setenv("PWD", left.pwd, 1)
    else
        calls.unsetenv("PWD")
    end
    fs.forgetWorkingDirectory()
    left = nil
end

-- A one-module program running in this process under a watching run: what its
-- chunk returned, and the state `commit` and `edit` work on.
local function running(source)
    local dir = temporaryProject({["main.nupp"] = source})
    local path = dir .. "/main.nupp"
    enter(dir)
    local watched, diagnostics = require("nupp.tools.cli.watchcore").open(path, compiler)
    if not watched then
        error("initial hot build failed: " .. tostring(diagnostics[1] and diagnostics[1].msg), 2)
    end
    opened[#opened + 1] = watched
    local value = watched.run()

    return value, {reload = rawget(_G, "debug").reload, path = path, dir = dir}
end

-- Writes a new version of the module and polls, which prepares it and commits
-- what it could stage.
local function edit(state, source)
    write(state.path, source)

    return state.reload.poll()
end

-- Commits a new version, which has to be one the running program can take.
local function commit(state, source)
    local before = state.reload.generation()
    local result = edit(state, source)
    if result.kind ~= "prepared" then
        error(
            "expected a committed generation, got " .. tostring(
                result.kind
            ) .. ": " .. tostring(result.diagnostics and result.diagnostics[1] and result.diagnostics[1].msg),
            2
        )
    end
    testAssert.eq(result.generation, before + 1, "committed generation")
    testAssert.eq(state.reload.generation(), before + 1, "the running generation")

    return result
end

function M.retainedFunctionUsesPatchedBodyAndCapturedCell()
    local before = table.concat(
        {
            "local value: integer = 1",
            "local function advance(by: integer): integer",
            "   value = value + by",
            "   return value",
            "end",
            "return {advance = advance}",
        },
        "\n"
    )
    local api, state = running(before)
    local retained = api.advance
    testAssert.eq(retained(1), 2, "initial implementation")
    commit(state, (before:gsub("value = value %+ by", "value = value + by * 2")))
    testAssert.eq(api.advance, retained, "public function identity")
    testAssert.eq(retained(1), 4, "patched implementation shares old value cell")
    testAssert.eq(state.reload.generation(), 2, "committed generation")
end

function M.anonymousClosuresArePatchIdentities()
    local before = table.concat(
        {
            "local handlers: {function(): integer} = {}",
            "local function register(handler: function(): integer): nil",
            "   handlers[#handlers + 1] = handler",
            "end",
            "register(function(): integer return 1 end)",
            "local function make(): function(): integer",
            "   return function(): integer return 10 end",
            "end",
            "return {handlers = handlers, made = make()}",
        },
        "\n"
    )
    local api, state = running(before)
    testAssert.eq(api.handlers[1](), 1)
    testAssert.eq(api.made(), 10)
    local after = before:gsub("return 1 end%)", "return 2 end)"):gsub("return 10 end", "return 20 end")
    commit(state, after)
    testAssert.eq(api.handlers[1](), 2, "a registered top-level closure takes its new body")
    testAssert.eq(api.made(), 20, "a closure made before the commit takes its new body")
end

function M.aChangedBodyMayAddAClosure()
    local before = table.concat({"local function compute(): integer", "   return 1", "end", "return compute",}, "\n")
    local compute, state = running(before)
    testAssert.eq(compute(), 1)
    -- The old body neither calls nor allocates and the new one does both.
    commit(
        state,
        table.concat(
            {
                "local function compute(): integer",
                "   local twice = function(n: integer): integer return n * 2 end",
                "   return twice(21)",
                "end",
                "return compute",
            },
            "\n"
        )
    )
    testAssert.eq(compute(), 42, "the replacement makes and calls its new closure")
    -- The closure the last commit added is one a later commit replaces.
    commit(
        state,
        table.concat(
            {
                "local function compute(): integer",
                "   local twice = function(n: integer): integer return n * 3 end",
                "   return twice(21)",
                "end",
                "return compute",
            },
            "\n"
        )
    )
    testAssert.eq(compute(), 63, "the added closure takes its own new body")
end

function M.rejectedCaptureChangeLeavesOldGenerationRunning()
    local before = table.concat(
        {"local value: integer = 3", "local function read(): integer", "   return value", "end", "return read",},
        "\n"
    )
    local retained, state = running(before)
    local result = edit(
        state,
        table.concat(
            {
                "local value: integer = 3",
                "local other: integer = 4",
                "local function read(): integer",
                "   return value + other",
                "end",
                "return read",
            },
            "\n"
        )
    )
    testAssert.eq(result.kind, "restart-required", "capture-changing edit is refused")
    testAssert.eq(result.diagnostics[1].code, "NUPP5001")
    testAssert.eq(state.reload.generation(), 1, "refusal does not publish a generation")
    testAssert.eq(retained(), 3, "old implementation remains callable")
end

function M.sessionRefusesSignatureAndDeclarationChanges()
    -- Nothing here is exported, so each refusal is the session's own rather than a
    -- changed module interface.
    local before = table.concat(
        {
            "local function size(p: number): number",
            "   return p",
            "end",
            "local function measure(): number",
            "   return size(1)",
            "end",
            "print(measure())",
        },
        "\n"
    )
    local cases = {
        {
            (before:gsub("p: number%): number", "p: number, scale: number): number"):gsub("size%(1%)", "size(1, 2)")),
            "callable-abi",
            "callable signature changed: size",
        },
        {
            before .. "\nlocal function extra(): integer return 1 end",
            "reloadable-declaration",
            "reloadable declaration was added: extra"
        },
    }
    for _, case in ipairs(cases) do
        local dir = temporaryProject({["main.nupp"] = before})
        local path = dir .. "/main.nupp"
        local session = loadedCompilerSession(dir, path)
        write(path, case[1])
        session:diskChanged(path, 2)
        local result = session:prepare({path})
        testAssert.eq(result.kind, "restart-required", case[3])
        testAssert.eq(result.reason.kind, case[2], case[3])
        assert(result.diagnostics[1].msg:find(case[3], 1, true), result.diagnostics[1].msg)
    end
end

function M.sessionRefusesRecordLayoutChanges()
    local before = table.concat(
        {
            "local record Point",
            "   x: number",
            "end",
            "local struct Pixel",
            "   red: uint8",
            "end",
            "local struct Flags",
            "   low: uint8 : 3",
            "   high: uint8 : 5",
            "end",
            "local record Sink",
            "   @writeonly level: integer",
            "   @readonly value: string",
            "   @writeonly value: string | integer",
            "end",
            "local function size(p: Point): number",
            "   return p.x",
            "end",
            "local function measure(): number",
            "   return size(Point(x = 1))",
            "end",
            "local function shade(p: Pixel): integer",
            "   return p.red",
            "end",
            "print(measure(), shade ~= nil)",
        },
        "\n"
    )
    local edits = {
        {"a record gains a field", "   x: number", "   x: number\n   y: number?"},
        -- No instruction of the module differs: only the layout says it changed.
        {"a record field changes type", "   x: number", "   x: integer"},
        {"a struct field changes width", "   red: uint8", "   red: uint16"},
        {"a struct gains a field", "   red: uint8", "   red: uint8\n   green: uint8"},
        -- The declared types stay: only the packing differs.
        {"a bitfield changes width", "   low: uint8 : 3", "   low: uint8 : 4"},
        {"a bitfield loses its width", "   low: uint8 : 3", "   low: uint8"},
        -- Nothing reads these, so only the type a write takes says they changed.
        {"a write-only field changes type", "@writeonly level: integer", "@writeonly level: number"},
        {"a field takes another type", "@writeonly value: string | integer", "@writeonly value: string | number"},
    }
    for _, case in ipairs(edits) do
        local dir = temporaryProject({["main.nupp"] = before})
        local path = dir .. "/main.nupp"
        local session = loadedCompilerSession(dir, path)
        local start, finish = before:find(case[2], 1, true)
        write(path, before:sub(1, start - 1) .. case[3] .. before:sub(finish + 1))
        session:diskChanged(path, 2)
        local result = session:prepare({path})
        testAssert.eq(result.kind, "restart-required", case[1])
        testAssert.eq(result.reason.kind, "record-layout", case[1])
        assert(result.diagnostics[1].msg:find("record layout changed in main", 1, true), result.diagnostics[1].msg)
        testAssert.eq(session.generation, 1, case[1])
    end

    -- A body edit beside unchanged layouts is still a patch.
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)
    write(path, (before:gsub("return p.x", "return p.x * 2")))
    session:diskChanged(path, 2)
    local result = session:prepare({path})
    testAssert.eq(result.kind, "prepared", result.diagnostics and result.diagnostics[1].msg)
end

function M.selfRecursionUsesNewPrivateImplementation()
    local before = table.concat(
        {
            "local function sum(n: integer): number",
            "   if n == 0 then return 0 end",
            "   return n + sum(n - 1)",
            "end",
            "return sum",
        },
        "\n"
    )
    local retained, state = running(before)
    testAssert.eq(retained(3), 6, "initial recursion")
    commit(state, (before:gsub("then return 0 end", "then return 1 end")))
    testAssert.eq(retained(3), 7, "replacement self recursion stays on replacement")
end

function M.mutualRecursionUsesTheNewestPartnerSlot()
    local before = table.concat(
        {
            "local M = {}",
            "function M.odd(n: integer): boolean",
            "   if n == 0 then return false end",
            "   return M.even(n - 1)",
            "end",
            "function M.even(n: integer): boolean",
            "   if n == 0 then return true end",
            "   return M.odd(n - 1)",
            "end",
            "return M",
        },
        "\n"
    )
    local api, state = running(before)
    commit(state, (before:gsub("if n == 0 then return false end", "if n == 0 then return true end")))
    testAssert.eq(api.even(1), true, "unchanged partner calls the patched odd")
end

function M.inlineRecordMethodKeepsItsPublicIdentity()
    local before = table.concat(
        {
            "local record Counter",
            "   value: integer",
            "   function add(self, by: integer): integer",
            "      return self.value + by",
            "   end",
            "end",
            "local function make(value: integer): Counter return Counter(value = value) end",
            "return {Counter = Counter, make = make}",
        },
        "\n"
    )
    local api, state = running(before)
    local instance = api.make(3)
    local retained = instance.add
    testAssert.eq(instance:add(2), 5)
    commit(state, (before:gsub("self.value %+ by", "self.value + by * 2")))
    testAssert.eq(instance.add, retained, "record method identity")
    testAssert.eq(instance:add(2), 7, "record method replacement")
end

function M.activeCallFinishesOnTheImplementationItEntered()
    local before = table.concat(
        {
            "local function value(commit: function(): nil): integer",
            "   commit()",
            "   return 1",
            "end",
            "return value",
        },
        "\n"
    )
    local retained, state = running(before)
    local committed = nil
    local oldResult = retained(function()
        committed = commit(state, (before:gsub("return 1", "return 2")))
    end)
    assert(committed, "the callback committed")
    testAssert.eq(oldResult, 1, "active call finishes on the body it entered")
    testAssert.eq(
        retained(function()
        end),
        2,
        "future calls enter the replacement"
    )
end

function M.refusedMultiFunctionEditPublishesNothing()
    local before = table.concat(
        {
            "local function first(): integer return 1 end",
            "local function second(): integer return 2 end",
            "return {first = first, second = second}",
        },
        "\n"
    )
    local api, state = running(before)
    local result = edit(
        state,
        table.concat(
            {
                "local captured: integer = 4",
                "local function first(): integer return 10 end",
                "local function second(): integer return 2 + captured end",
                "return {first = first, second = second}",
            },
            "\n"
        )
    )
    -- `first` alone could have been replaced. The session refuses the edit for
    -- `second`, before anything is staged.
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(state.reload.generation(), 1)
    testAssert.eq(api.first(), 1, "earlier valid candidate was not published")
    testAssert.eq(api.second(), 2, "failing candidate was not published")
end

function M.refusedStageOrPublishLeavesTheSessionOnItsGeneration()
    local function source(first, second)
        return table.concat(
            {
                ("local function first(): integer return %d end"):format(first),
                ("local function second(): integer return %d end"):format(second),
                "return {first = first, second = second}",
            },
            "\n"
        )
    end

    local dir = temporaryProject({["main.nupp"] = source(1, 2)})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)
    local live = session.running.main
    local refuseStage, refusePublish = true, false
    local staged, published = 0, 0
    -- The driver the watching command polls, around a host that refuses.
    local driver = require("nupp.tools.cli.watch").driver(session, nil, function(result)
        staged = staged + 1
        testAssert.eq(#session.prepared[result.generation].chunks, 1, "both changed bodies arrive in one chunk")
        if refuseStage then
            return nil, "the host refused the staged bodies"
        end

        return function()
            published = published + 1
            if refusePublish then
                return false, "the host refused to publish"
            end

            return true
        end
    end)

    write(path, source(10, 20))
    local refused = driver.poll()
    testAssert.eq(refused.kind, "restart-required")
    testAssert.eq(refused.diagnostics[1].code, "NUPP5001")
    assert(refused.diagnostics[1].msg:find("refused the staged bodies", 1, true), refused.diagnostics[1].msg)
    testAssert.eq(published, 0, "a refused stage is never published")
    testAssert.eq(session.generation, 1)
    assert(session.running.main == live, "the running manifest is the one that loaded")
    testAssert.eq(driver.poll().kind, "no-change", "the refused edit is not offered again")

    refuseStage, refusePublish = false, true
    write(path, source(11, 21))
    local unpublished = driver.poll()
    testAssert.eq(unpublished.kind, "diagnostics")
    assert(unpublished.diagnostics[1].msg:find("refused to publish", 1, true), unpublished.diagnostics[1].msg)
    testAssert.eq(session.generation, 1)
    assert(session.running.main == live, "a refused publish commits nothing")

    refusePublish = false
    write(path, source(12, 22))
    local committed = driver.poll()
    testAssert.eq(committed.kind, "prepared")
    testAssert.eq(committed.generation, 2)
    testAssert.eq(session.generation, 2)
    testAssert.eq(staged, 3)
    testAssert.eq(published, 2)
    assert(session.running.main ~= live, "the commit moves the session to the staged manifest")
end

function M.sessionAdvancesOnlyAfterCommitAcknowledgement()
    local before = table.concat(
        {
            "local value: integer = 1",
            "local function changed(by: integer): integer",
            "   value = value + by",
            "   return value",
            "end",
            "local function untouched(): integer return 9 end",
            "return {changed = changed, untouched = untouched}",
        },
        "\n"
    )
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)
    write(path, (before:gsub("value = value %+ by", "value = value + by * 2")))
    session:diskChanged(path, 2)
    local prepared = session:prepare({path})
    testAssert.eq(prepared.kind, "prepared")
    local chunks = session.prepared[prepared.generation].chunks
    testAssert.eq(#chunks, 1, "one module changed")
    testAssert.eq(chunks[1].module, "main")
    assert(#chunks[1].code > 0, "the changed module's chunk waits to be staged")
    testAssert.eq(session.generation, 1, "prepare does not advance compiler baseline")
    session:committed(2)
    testAssert.eq(session.generation, 2)
end

function M.movedLinesAreNoChange()
    local before = "local function value(): integer\n   return 1\nend\nreturn value"
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)
    write(path, "-- a comment\n\n" .. before)
    session:diskChanged(path, 2)
    testAssert.eq(session:prepare({path}).kind, "no-change")
end

function M.sessionSkipsUnloadedChangedModules()
    local dir = temporaryProject({
        ["main.nupp"] = "local function main(): integer return 1 end\nreturn main",
        ["later.nupp"] = "local function later(): integer return 1 end\nreturn later",
    })
    local mainPath = dir .. "/main.nupp"
    local laterPath = dir .. "/later.nupp"
    local session = loadedCompilerSession(dir, mainPath)
    write(laterPath, "local function later(): integer return 2 end\nreturn later")
    session:diskChanged(laterPath, 2)
    local result = session:prepare({laterPath})
    testAssert.eq(result.kind, "no-change", "an unloaded module has no running code to patch")
end

function M.sessionReportsStructuralChangesAsRestartRequired()
    local before = "local function value(): integer return 1 end\nreturn value"
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)
    write(path, "local added: integer = 2\n" .. before)
    session:diskChanged(path, 2)
    local result = session:prepare({path})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.diagnostics[1].code, "NUPP5001")
    testAssert.eq(result.reason.kind, "source-structure")
    testAssert.eq(result.reason.dependency, "main")
    testAssert.eq(result.reason.path, path)
end

function M.sessionRestartsBeforeAChangedSoALayoutCanReachLiveStorage()
    local before = table.concat(
        {
            "local soa = table.Array",
            "local ffi = require(\"ffi\")",
            "local struct Particle",
            "   x: float",
            "   y: float",
            "end",
            "local function fingerprint(): string",
            "   return soa.layoutof(ffi.typeof<Particle>()).fingerprint",
            "end",
            "return fingerprint",
        },
        "\n"
    )
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)

    write(path, before:gsub("y: float", "y: int32"))
    session:diskChanged(path, 2)
    local result = session:prepare({path})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.diagnostics[1].code, "NUPP5001")
end

function M.sessionRechecksLoadedModulesAfterDeclarationChanges()
    local dir = temporaryProject({
        ["model.nupp"] = "local model = {}\ntype model.Watched = number\nreturn model\n",
        [
            "main.nupp"
        ] = table.concat(
            {
                "local model = require(\"model\")",
                "local function add(value: model.Watched): number",
                "   return value + 1",
                "end",
                "return add",
            },
            "\n"
        ),
    })
    local mainPath = dir .. "/main.nupp"
    local modelPath = dir .. "/model.nupp"
    local session = loadedCompilerSession(dir, mainPath)

    write(modelPath, "local model = {}\ntype model.Watched = string\nreturn model\n")
    session:diskChanged(modelPath, 2)
    local result = session:prepare({modelPath})
    testAssert.eq(result.kind, "diagnostics", "dependent is type-checked before patching")
    assert(result.diagnostics[1].code:match("^NUPP[123]"), "expected a fatal type diagnostic")
end

function M.sessionRejectsSemanticSignatureChangesWithTheSameSpelling()
    local dir = temporaryProject({
        ["model.nupp"] = "local model = {}\ntype model.Watched = int32\nreturn model\n",
        [
            "main.nupp"
        ] = table.concat(
            {
                "local model = require(\"model\")",
                "local function identity(value: model.Watched): model.Watched",
                "   return value",
                "end",
                "return identity",
            },
            "\n"
        ),
    })
    local mainPath = dir .. "/main.nupp"
    local modelPath = dir .. "/model.nupp"
    local session = loadedCompilerSession(dir, mainPath)

    write(modelPath, "local model = {}\ntype model.Watched = int64\nreturn model\n")
    session:diskChanged(modelPath, 2)
    local result = session:prepare({modelPath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.diagnostics[1].code, "NUPP5001")
    testAssert.eq(result.reason.kind, "project-declaration")
    testAssert.eq(result.reason.dependency, "Watched")
    testAssert.eq(result.reason.path, modelPath)
    testAssert.eq(result.reason.consumer, "main")
    assert(result.diagnostics[1].msg:find(modelPath, 1, true), result.diagnostics[1].msg)
    assert(result.diagnostics[1].msg:find("required by main", 1, true), result.diagnostics[1].msg)
end

function M.sessionRechecksCallableFactsWithoutTreatingThemAsAbi()
    for _, guarded in ipairs({false, true}) do
        local body = "return dependency.identity(value)"
        if guarded then
            body = "@noalloc do " .. body .. " end"
        end
        local dir = temporaryProject({
            [
                "dependency.nupp"
            ] = "local M = {}\nfunction M.identity(value: integer): integer return value end\nreturn M",
            [
                "main.nupp"
            ] = "local dependency = require(\"dependency\")\nlocal function work(value: integer): integer "
            .. body
            .. " end\nreturn work",
        })
        local path = dir .. "/dependency.nupp"
        local session = loadedCompilerSession(dir, dir .. "/main.nupp")
        write(
            path,
            "local M = {}\nfunction M.identity(value: integer): integer local allocated = {value}; return value end\nreturn M"
        )
        session:diskChanged(path, 2)
        local result = session:prepare({path})
        testAssert.eq(result.kind, guarded and "diagnostics" or "no-change")
        if guarded then
            local found = false
            for _, diagnostic in ipairs(result.diagnostics) do
                found = found or diagnostic.code == "NUPP2710"
            end
            assert(found, "changed inferred effects revalidate loaded caller guards")
        end
    end
end

function M.sessionNamesTheImportedModuleWhoseInterfaceChanged()
    local dir = temporaryProject({
        [
            "dependency.nupp"
        ] = table.concat(
            {"local M = {}", "function M.identity(value: int32): int32 return value end", "return M",},
            "\n"
        ),
        ["main.nupp"] = "local dependency = require(\"dependency\")\nreturn dependency.identity\n",
    })
    local mainPath = dir .. "/main.nupp"
    local dependencyPath = dir .. "/dependency.nupp"
    local session = loadedCompilerSession(dir, mainPath)

    write(
        dependencyPath,
        table.concat({"local M = {}", "function M.identity(value: int64): int64 return value end", "return M",}, "\n")
    )
    session:diskChanged(dependencyPath, 2)
    local result = session:prepare({dependencyPath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "module-interface")
    testAssert.eq(result.reason.dependency, "dependency")
    testAssert.eq(result.reason.path, dependencyPath)
    testAssert.eq(result.reason.consumer, "main")
    assert(result.diagnostics[1].msg:find("module interface dependency", 1, true), result.diagnostics[1].msg)
    assert(result.diagnostics[1].msg:find(dependencyPath, 1, true), result.diagnostics[1].msg)
end

function M.sessionRejectsChangedCLayoutsBeforePatching()
    local dir = temporaryProject({
        [
            "native.nupp"
        ] = table.concat({"cdef struct hot_point", "   value: int32", "end", "return {hot_point = hot_point}",}, "\n"),
        ["main.nupp"] = table.concat({"local native = require(\"native\")", "return native.hot_point",}, "\n"),
    })
    local mainPath = dir .. "/main.nupp"
    local nativePath = dir .. "/native.nupp"
    local session = loadedCompilerSession(dir, mainPath)

    write(
        nativePath,
        table.concat({"cdef struct hot_point", "   value: int64", "end", "return {hot_point = hot_point}",}, "\n")
    )
    session:diskChanged(nativePath, 2)
    local result = session:prepare({nativePath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.diagnostics[1].code, "NUPP5001")
    testAssert.eq(result.reason.kind, "c-declaration")
    testAssert.eq(result.reason.dependency, "hot_point")
    testAssert.eq(result.reason.path, nativePath)
    testAssert.eq(result.reason.consumer, "main")
    assert(result.diagnostics[1].msg:find("C declarations in module hot_point", 1, true), result.diagnostics[1].msg)
    assert(result.diagnostics[1].msg:find(nativePath, 1, true), result.diagnostics[1].msg)
end

function M.sessionKeysCDeclarationsIndependentOfOrder()
    local before = table.concat(
        {
            "cdef function hot_first(value: int32): int32",
            "cdef function hot_second(value: int32): int32",
            "local function value(n: int32): int32 return hot_first(n) end",
            "return value",
        },
        "\n"
    )
    local after = table.concat(
        {
            "cdef function hot_second(value: int32): int32",
            "cdef function hot_first(value: int32): int32",
            "local function value(n: int32): int32 return hot_first(n) end",
            "return value",
        },
        "\n"
    )
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)

    write(path, after)
    session:diskChanged(path, 2)
    -- Order is not part of the keyed C comparison, and a declaration is nothing
    -- the module's top level runs, so moving one changes nothing that is running.
    local result = session:prepare({path})
    testAssert.eq(result.kind, "no-change", "declaration order is not part of keyed C ABI semantics")
end

function M.sessionKeysCFunctionsByDecodedLibraryAndSymbol()
    local before = table.concat(
        {
            "cdef function hot_library_value(): int32 from \"hot\\045one\"",
            "local function value(): int32 return 1 end",
            "return value",
        },
        "\n"
    )
    local equivalent = before:gsub("\\045", "-")
    local changed = equivalent:gsub('"hot%-one"', '"hot-two"')
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)

    write(path, equivalent)
    session:diskChanged(path, 2)
    testAssert.eq(session:prepare({path}).kind, "no-change", "equivalent library literal spelling changes C identity")

    write(path, changed)
    session:diskChanged(path, 3)
    local result = session:prepare({path})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "c-declaration")
    testAssert.eq(result.reason.dependency, "hot_library_value")
end

function M.sessionRejectsNewCUseMissingFromTheRunningModule()
    local before = table.concat({"local function value(n: int32): int32 return n end", "return value",}, "\n")
    local after = table.concat(
        {
            "local function value(n: int32): int32",
            "   cdef function hot_late(value: int32): int32",
            "   return hot_late(n)",
            "end",
            "return value",
        },
        "\n"
    )
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)

    write(path, after)
    session:diskChanged(path, 2)
    local result = session:prepare({path})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "c-declaration")
    testAssert.eq(result.reason.dependency, "hot_late")
end

function M.sessionKeepsRawFfiDeclarationsOnTheConservativeFallback()
    local before = table.concat(
        {
            "local ffi = require(\"ffi\")",
            "local function declare(): nil",
            "   ffi.cdef(\"int hot_raw(int value);\")",
            "end",
            "return declare",
        },
        "\n"
    )
    local after = before:gsub("int hot_raw", "long hot_raw")
    local dir = temporaryProject({["main.nupp"] = before})
    local path = dir .. "/main.nupp"
    local session = loadedCompilerSession(dir, path)

    write(path, after)
    session:diskChanged(path, 2)
    local result = session:prepare({path})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "c-declaration")
    testAssert.eq(result.reason.identity, "<module-wide C fallback>")
end

-- The core has no `ffi` of its own, so the lowered call is run against one
-- that records what it was passed.
function M.aRawFfiDeclarationPassesItsTextToTheCall()
    local source = table.concat(
        {
            "local ffi = require(\"ffi\")",
            "local function declare(): nil",
            "   ffi.cdef(\"int hot_raw(int value);\")",
            "end",
            "return declare",
        },
        "\n"
    )
    local loaded = package.loaded
    local kept = loaded.ffi
    local calls = {}
    loaded.ffi = {
        cdef = function(...)
            calls[#calls + 1] = {n = select("#", ...), ...}
        end
    }
    local ok, problem = pcall(function()
        local declare = running(source)
        testAssert.eq(#calls, 0, "the declaration waits for its call")
        declare()
    end)
    loaded.ffi = kept
    assert(ok, problem)
    testAssert.eq(#calls, 1, "calls of cdef")
    testAssert.eq(calls[1].n, 1, "arguments of cdef")
    testAssert.eq(calls[1][1], "int hot_raw(int value);")
end

function M.sessionTracksDeriveProviderFilesystemInputs()
    local source = table.concat(
        {
            "local M = {}",
            "interface M.Labelled",
            "   label: function(self): string",
            "end",
            "function M.labelValue(value: string): string return value end",
            "@comptime function M.derive(info: types.derive.Info): types.derive.Result<M.Labelled>",
            "   local label = types.derive.file(\"schema.txt\")",
            "   return types.derive.implement({methods = {",
            "      label = types.derive.forward({helper = types.derive.helper(M, \"labelValue\"), arguments = {types.derive.constant(label)}}),",
            "   }})",
            "end",
            "@derive(M.derive)",
            "record M.Value",
            "   value: integer",
            "end",
            "return M",
        },
        "\n"
    )
    local dir = temporaryProject({["schema.txt"] = "version one", ["main.nupp"] = source})
    local path = dir .. "/main.nupp"
    local inputPath = require("nupp.compiler.fs").canonical(dir .. "/schema.txt")
    local session = loadedCompilerSession(dir, path)
    local observed = false
    for _, input in ipairs(session:watchedInputs()) do
        if input.path == inputPath and input.kind == "provider-file" then
            observed = true
        end
    end
    assert(observed, "provider filesystem input joins the dynamic watch set")

    write(inputPath, "version two")
    session:diskChanged(inputPath, 2)
    local result = session:prepare({inputPath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "provider-input")
    testAssert.eq(result.reason.dependency, "schema.txt")
    testAssert.eq(result.reason.path, inputPath)
end

-- The provider is given the file's bytes, and the method it derives answers
-- them when the lowered module runs.
function M.aDerivedMethodAnswersItsProviderFile()
    local source = table.concat(
        {
            "local M = {}",
            "interface M.Labelled",
            "   label: function(self): string",
            "end",
            "function M.labelValue(value: string): string return value end",
            "@comptime function M.derive(info: types.derive.Info): types.derive.Result<M.Labelled>",
            "   local label = types.derive.file(\"schema.txt\")",
            "   return types.derive.implement({methods = {",
            "      label = types.derive.forward({helper = types.derive.helper(M, \"labelValue\"), arguments = {types.derive.constant(label)}}),",
            "   }})",
            "end",
            "@derive(M.derive)",
            "record M.Value",
            "   value: integer",
            "end",
            "function M.label(): string return M.Value(value = 1):label() end",
            "return M",
        },
        "\n"
    )
    local dir = temporaryProject({["schema.txt"] = "version one\0\255 and more", ["main.nupp"] = source})
    local path = dir .. "/main.nupp"
    -- The provider's file is named from the project root, which a watching
    -- run takes from the working directory.
    if not enter(dir) then
        return require("assert").suite.skip("this run cannot change its working directory")
    end
    local watched, diagnostics = require("nupp.tools.cli.watchcore").open(path, compiler)
    if not watched then
        error("initial hot build failed: " .. tostring(diagnostics[1] and diagnostics[1].msg))
    end
    opened[#opened + 1] = watched
    testAssert.eq(watched.run().label(), "version one\0\255 and more")
end

function M.deriveProviderFilesystemInputsRequireLiteralPaths()
    local source = table.concat(
        {
            "local M = {}",
            "interface M.Contract",
            "   value: function(self): string",
            "end",
            "function M.value(): string return \"value\" end",
            "@comptime function M.derive(info: types.derive.Info): types.derive.Result<M.Contract>",
            "   local path = \"schema.txt\"",
            "   local schema = types.derive.file(path)",
            "   return types.derive.implement({methods = {value = types.derive.forward({helper = types.derive.helper(M, \"value\"), arguments = {}})}})",
            "end",
            "@derive(M.derive)",
            "record M.Value end",
            "return M",
        },
        "\n"
    )
    local dir = temporaryProject({["schema.txt"] = "value", ["main.nupp"] = source})
    local session = newSession(dir)
    local result = session:initial({dir .. "/main.nupp"})
    testAssert.eq(result.kind, "diagnostics")
    testAssert.eq(result.diagnostics[1].code, "NUPP2810")
    assert(result.diagnostics[1].msg:find("string literal", 1, true), result.diagnostics[1].msg)
end

function M.deriveProviderFilesystemInputsStayInsideTheProject()
    local source = table.concat(
        {
            "local M = {}",
            "interface M.Contract",
            "   value: function(self): string",
            "end",
            "function M.value(): string return \"value\" end",
            "@comptime function M.derive(info: types.derive.Info): types.derive.Result<M.Contract>",
            "   local schema = types.derive.file(\"../outside.txt\")",
            "   return types.derive.implement({methods = {value = types.derive.forward({helper = types.derive.helper(M, \"value\"), arguments = {}})}})",
            "end",
            "@derive(M.derive)",
            "record M.Value end",
            "return M",
        },
        "\n"
    )
    local dir = temporaryProject({["main.nupp"] = source})
    local session = newSession(dir)
    local result = session:initial({dir .. "/main.nupp"})
    testAssert.eq(result.kind, "diagnostics")
    local escaped
    for _, diagnostic in ipairs(result.diagnostics) do
        if diagnostic.code == "NUPP2810" and diagnostic.msg:find("escapes the project root", 1, true) then
            escaped = diagnostic
        end
    end
    assert(escaped, "project-escaping derive.file did not report NUPP2810")
end

function M.sessionIgnoresUnrelatedDeclarationChanges()
    local dir = temporaryProject({
        ["model.nupp"] = "local model = {}\ntype model.Watched = number\nreturn model\n",
        ["other.nupp"] = "local other = {}\ntype other.Unused = number\nreturn other\n",
        ["main.nupp"] = "local model = require(\"model\")\nlocal value: model.Watched = 1\nreturn value\n",
    })
    local mainPath = dir .. "/main.nupp"
    local otherPath = dir .. "/other.nupp"
    local session = loadedCompilerSession(dir, mainPath)

    write(otherPath, "local other = {}\ntype other.Unused = string\nreturn other\n")
    session:diskChanged(otherPath, 2)
    local result = session:prepare({otherPath})
    testAssert.eq(result.kind, "no-change", "a module nothing loaded requires stops at the query boundary")
end

function M.sessionObservesHeaderSemanticsAndIgnoresComments()
    local dir = temporaryProject({
        ["api.h"] = "int hot_header_value(void);\n",
        [
            "main.nupp"
        ] = table.concat(
            {
                "local api = cheader(\"api.h\")",
                "local function value(): integer return api.hot_header_value() end",
                "return value",
            },
            "\n"
        ),
    })
    local sourcePath = dir .. "/main.nupp"
    local headerPath = dir .. "/api.h"
    local session = loadedCompilerSession(dir, sourcePath)
    local watched = {}
    for _, input in ipairs(session:watchedInputs()) do
        watched[input.path] = input.kind
    end
    local absoluteHeader = require("nupp.compiler.fs").canonical(headerPath)
    testAssert.eq(watched[absoluteHeader], "header", "direct header joins the watch set")

    write(headerPath, "/* spelling only */\nint hot_header_value(void);\n")
    session:diskChanged(absoluteHeader, 2)
    testAssert.eq(
        session:prepare({
            absoluteHeader
        }).kind,
        "no-change",
        "comment-only header edit has the same declarations"
    )

    write(headerPath, "long hot_header_value(void);\n")
    session:diskChanged(absoluteHeader, 2)
    local changed = session:prepare({absoluteHeader})
    testAssert.eq(changed.kind, "restart-required")
    testAssert.eq(changed.reason.kind, "header-abi")
    testAssert.eq(changed.reason.path, absoluteHeader)
    assert(changed.diagnostics[1].msg:find("api.h", 1, true), changed.diagnostics[1].msg)
end

function M.sessionTracksPreprocessedHeaderClosure()
    if os.execute("cc --version >/dev/null 2>&1") ~= 0 then
        return require("assert").suite.skip("cc is unavailable")
    end
    local dir = temporaryProject({
        ["nested.h"] = "typedef int hot_nested_value;\n",
        ["api.h"] = '#include "nested.h"\nhot_nested_value hot_nested(void);\n',
        [
            "main.nupp"
        ] = table.concat(
            {
                "local api = cheader(\"api.h\", nil, \"preprocess\")",
                "local function value(): integer return api.hot_nested() end",
                "return value",
            },
            "\n"
        ),
    })
    local sourcePath = dir .. "/main.nupp"
    local nestedPath = require("nupp.compiler.fs").canonical(dir .. "/nested.h")
    local session = loadedCompilerSession(dir, sourcePath)
    local found = false
    for _, input in ipairs(session:watchedInputs()) do
        if input.path == nestedPath then
            found = true
        end
    end
    assert(found, "nested preprocessor input joins the watch set")
    write(nestedPath, "typedef long hot_nested_value;\n")
    session:diskChanged(nestedPath, 2)
    local result = session:prepare({nestedPath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "header-abi")
end

function M.sessionPinsAndObservesMappedNativeArtifacts()
    local dir = temporaryProject({
        ["libmini.bin"] = "generation one",
        ["nupp.lua"] = "return { hotreload = { libraries = { mini = \"libmini.bin\" } } }\n",
        [
            "main.nupp"
        ] = table.concat(
            {
                "cdef function hot_mini_value(): int32 from \"mini\"",
                "local function value(): number return hot_mini_value() end",
                "return value",
            },
            "\n"
        ),
    })
    local sourcePath = dir .. "/main.nupp"
    local artifactPath = require("nupp.compiler.fs").absolute(dir .. "/libmini.bin")
    local session = newSession(dir)
    local built = session:initial({sourcePath})
    testAssert.eq(built.kind, "initial")
    session:loaded(built.entryManifest.module, 1, built.entryManifest)
    -- The spelling generation pins, asked of the session rather than written again
    -- here: a project directory reached through a link or a short name resolves to
    -- something other than its own absolute spelling, and on Windows most temporary
    -- directories are short names. The edits below stay on the configured spelling,
    -- which is what a change is reported against.
    local pinnedPath = nil
    for _, input in ipairs(session:watchedInputs()) do
        if input.kind == "native-artifact" then
            pinnedPath = input.path
        end
    end
    assert(pinnedPath, "mapped artifact joins the watch set")
    assert(built.entryCode:find(pinnedPath, 1, true), "watch generation loads the artifact it pins")
    write(artifactPath, "generation two")
    session:diskChanged(artifactPath, 2)
    local result = session:prepare({artifactPath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "native-artifact")
    testAssert.eq(result.reason.path, artifactPath)
    assert(os.remove(artifactPath))
    session:diskChanged(artifactPath, 3)
    local missing = session:prepare({artifactPath})
    testAssert.eq(missing.kind, "restart-required")
    testAssert.eq(missing.reason.kind, "native-artifact")
end

function M.sessionReportsUnmappedNativeIdentityOnce()
    local dir = temporaryProject({
        ["main.nupp"] = "cdef function hot_unverified(): int32 from \"bare\"\nreturn hot_unverified\n",
    })
    local path = dir .. "/main.nupp"
    local session = newSession(dir)
    local built = session:initial({path})
    local first = session:loaded(built.entryManifest.module, 1, built.entryManifest)
    testAssert.eq(first.unverifiedLibraries[1], "bare")
end

function M.sessionPinsLogicalLibrariesWithoutASeparateReloadMapping()
    local library = require("nupp.compiler.project.libraries").filename("mini")
    local dir = temporaryProject({
        ["native/" .. library] = "generation one",
        ["nupp.lua"] = 'return {libraries = {mini = {search = {"native"}}}}\n',
        [
            "main.nupp"
        ] = "cdef function hot_mini_value(): int32 from \"mini\"\n"
        .. "local function value(): number return hot_mini_value() end\nreturn value\n",
    })
    local sourcePath = dir .. "/main.nupp"
    local artifactPath = require("nupp.compiler.fs").absolute(dir .. "/native/" .. library)
    local session = newSession(dir)
    local built = session:initial({sourcePath})
    testAssert.eq(built.kind, "initial")
    session:loaded(built.entryManifest.module, 1, built.entryManifest)
    local pinned
    for _, input in ipairs(session:watchedInputs()) do
        if input.kind == "native-artifact" then
            pinned = input.path
        end
    end
    assert(pinned and built.entryCode:find(pinned, 1, true), "the logical binding loads the observed artifact")
    write(artifactPath, "generation two")
    session:diskChanged(artifactPath, 2)
    local result = session:prepare({artifactPath})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "native-artifact")
end

function M.projectLogicalLibrariesPinAndObserveTheirCompanions()
    local libraries = require("nupp.compiler.project.libraries")
    local fs = require("nupp.compiler.fs")
    local physics, companion = libraries.filename("physics"), libraries.filename("companion")
    for _, edited in ipairs({physics, companion}) do
        local dir = temporaryProject({
            [
                "nupp.lua"
            ] = 'return { libraries = { physics = { search = {"."}, dependencies = {"companion"} }, companion = { search = {"."} } } }',
            [physics] = "physics generation one",
            [companion] = "companion generation one",
            -- The authored name is an escaped literal, decoded as the checker decodes
            -- it.
            [
                "main.nupp"
            ] = 'cdef function hot_logical_value(): int32 from "\\112hysics"\n'
            .. "local function value(): number return hot_logical_value() end\nreturn value\n",
        })
        local session = newSession(dir)
        local built = session:initial({dir .. "/main.nupp"})
        testAssert.eq(built.kind, "initial")
        local notices = session:loaded(built.entryManifest.module, 1, built.entryManifest)
        testAssert.eq(#notices.unverifiedLibraries, 0, "declared logical libraries have pinned identities")
        local watched = {}
        for _, input in ipairs(session:watchedInputs()) do
            if input.kind == "native-artifact" then
                watched[input.path] = true
            end
        end
        assert(watched[fs.absolute(dir .. "/" .. physics)], "the selected library is watched")
        assert(watched[fs.absolute(dir .. "/" .. companion)], "its declared companion is watched")
        local path = fs.absolute(dir .. "/" .. edited)
        write(path, "native generation two")
        session:diskChanged(path, 2)
        local prepared = session:prepare({path})
        testAssert.eq(prepared.kind, "restart-required")
        testAssert.eq(prepared.reason.kind, "native-artifact")
        testAssert.eq(prepared.reason.path, path)
    end
end

function M.rawDefaultLibraryNameCanBePinned()
    local dir = temporaryProject({
        ["nupp.lua"] = 'return { hotreload = { libraries = { ["<default>"] = "pinned.bin" } } }',
        ["pinned.bin"] = "native bytes",
        [
            "main.nupp"
        ] = 'cdef function hot_raw_default(): int32 from "<default>"\n'
        .. "local function value(): number return hot_raw_default() end\nreturn value\n",
    })
    local session = newSession(dir)
    local built = session:initial({dir .. "/main.nupp"})
    testAssert.eq(built.kind, "initial")
    local notices = session:loaded(built.entryManifest.module, 1, built.entryManifest)
    testAssert.eq(#notices.unverifiedLibraries, 0, "a literal loader name is a library a pin can name")
    assert(built.entryCode:find(session.libraryPaths["<default>"], 1, true), "the module loads the pinned artifact")
end

function M.aDefaultPinFollowsTheDeclarationACallResolvesTo()
    -- A direct call names its library and symbol in one constant.
    for _, second in ipairs({'from "<default>"', ""}) do
        local dir = temporaryProject({
            ["nupp.lua"] = 'return { hotreload = { libraries = { ["<default>"] = "pinned.bin" } } }',
            ["pinned.bin"] = "native bytes",
            [
                "main.nupp"
            ] = 'cdef function hot_twice(): int32 from "<default>"\n'
            .. "local function first(): number return hot_twice() end\n"
            .. "cdef function hot_twice(): int32 "
            .. second
            .. "\nlocal function value(): number return hot_twice() + first() end\nreturn value\n",
        })
        local session = newSession(dir)
        local built = session:initial({dir .. "/main.nupp"})
        testAssert.eq(built.kind, "initial")
        local pinned = "\0" .. session.libraryPaths["<default>"] .. "\0hot_twice"
        assert(built.entryCode:find(pinned, 1, true), "a call of the pinned declaration loads the pinned artifact")
        testAssert.eq(
            built.entryCode:find("\0\0hot_twice", 1, true) ~= nil,
            second == "",
            "a call of a declaration with no pin loads from the default namespace"
        )
    end
end

function M.explicitHotLibraryPinsOverrideLogicalResolutionIncludingMissingFiles()
    local name = require("nupp.compiler.project.libraries").filename("physics")
    for _, missing in ipairs({false, true}) do
        local files = {
            [
                "nupp.lua"
            ] = 'return { libraries = { physics = {search = {"."}} }, hotreload = { libraries = {physics = "pinned.bin"} } }',
            ["pinned.bin"] = "explicit development artifact",
            [
                "main.nupp"
            ] = 'cdef function hot_explicit_pin(): int32 from "physics"\n'
            .. "local function value(): number return hot_explicit_pin() end\nreturn value\n",
        }
        if not missing then
            files[name] = "ordinary selected artifact"
        end
        local dir = temporaryProject(files)
        local session = newSession(dir)
        local built = session:initial({dir .. "/main.nupp"})
        testAssert.eq(built.kind, "initial", "an explicit pin supplies the watch-mode resolution")
        assert(built.entryCode:find(session.libraryPaths.physics, 1, true), "the module loads the pinned artifact")
        local selected = require("nupp.compiler.fs").canonical(dir .. "/" .. name)
        assert(not built.entryCode:find(selected, 1, true), "the logical resolution is replaced")
    end
end

function M.headerWatchPathsCollapseDuplicateSpellingsButKeepConsumers()
    local dir = temporaryProject({
        ["api.h"] = "int hot_duplicate(void);\n",
        [
            "main.nupp"
        ] = table.concat(
            {
                "local first = cheader(\"api.h\")",
                "local second = cheader(\"./api.h\")",
                "local function value(): number return first.hot_duplicate() + second.hot_duplicate() end",
                "return value",
            },
            "\n"
        ),
    })
    local session = loadedCompilerSession(dir, dir .. "/main.nupp")
    local headerPath = require("nupp.compiler.fs").canonical(dir .. "/api.h")
    local watchedCount = 0
    for _, input in ipairs(session:watchedInputs()) do
        if input.path == headerPath then
            watchedCount = watchedCount + 1
        end
    end
    testAssert.eq(watchedCount, 1, "canonical header path is polled once")
    local manifest = session.running.main
    local consumers = 0
    for _, input in pairs(manifest.abi.inputs) do
        if input.kind == "header" and input.sourcePath == headerPath then
            consumers = consumers + 1
        end
    end
    testAssert.eq(consumers, 2, "each cheader site retains its consumer record")
end

function M.deletedHeaderRejectsWithoutLosingTheRunningManifest()
    local dir = temporaryProject({
        ["api.h"] = "int hot_deleted(void);\n",
        ["main.nupp"] = "local api = cheader(\"api.h\")\nreturn api.hot_deleted\n",
    })
    local path = dir .. "/main.nupp"
    local headerPath = require("nupp.compiler.fs").canonical(dir .. "/api.h")
    local session = loadedCompilerSession(dir, path)
    assert(os.remove(headerPath))
    session:diskChanged(headerPath, 3)
    local result = session:prepare({headerPath})
    testAssert.eq(result.kind, "diagnostics")
    testAssert.eq(result.diagnostics[1].code, "NUPP2302")
    local retained = false
    for _, input in ipairs(session:watchedInputs()) do
        if input.path == headerPath then
            retained = true
        end
    end
    assert(retained, "the missing retained input remains watched")
end

function M.unloadedModuleDoesNotObserveItsHeader()
    local dir = temporaryProject({
        ["later.h"] = "int hot_later(void);\n",
        ["later.nupp"] = "local api = cheader(\"later.h\")\nreturn api.hot_later\n",
        ["main.nupp"] = "local function main(): integer return 1 end\nreturn main\n",
    })
    local session = loadedCompilerSession(dir, dir .. "/main.nupp")
    local headerPath = require("nupp.compiler.fs").canonical(dir .. "/later.h")
    for _, input in ipairs(session:watchedInputs()) do
        assert(input.path ~= headerPath, "an unloaded module must not contribute external inputs")
    end
end

function M.mappedNativeSymlinkRetargetRequiresRestart()
    if package.config:sub(1, 1) == "\\" then
        return require("assert").suite.skip("symbolic-link fixture is POSIX-only")
    end
    local dir = temporaryProject({
        ["one.bin"] = "identical bytes",
        ["two.bin"] = "identical bytes",
        ["nupp.lua"] = "return { hotreload = { libraries = { mini = \"current.bin\" } } }\n",
        ["main.nupp"] = "cdef function hot_symlink(): int32 from \"mini\"\nreturn hot_symlink\n",
    })
    testAssert.eq(os.execute(("ln -s '%s/one.bin' '%s/current.bin'"):format(dir, dir)), 0)
    local session = newSession(dir)
    local built = session:initial({dir .. "/main.nupp"})
    local firstTarget = require("nupp.compiler.fs").absolute(dir .. "/one.bin")
    assert(built.entryCode:find(firstTarget, 1, true), "watch generation pins the resolved target")
    session:loaded(built.entryManifest.module, 1, built.entryManifest)
    assert(os.remove(dir .. "/current.bin"))
    testAssert.eq(os.execute(("ln -s '%s/two.bin' '%s/current.bin'"):format(dir, dir)), 0)
    local link = require("nupp.compiler.fs").absolute(dir .. "/current.bin")
    session:diskChanged(link, 2)
    local result = session:prepare({link})
    testAssert.eq(result.kind, "restart-required")
    testAssert.eq(result.reason.kind, "native-artifact")
end

function M.headerDependencyClosureGrowsAndShrinksAfterNoChange()
    if os.execute("cc --version >/dev/null 2>&1") ~= 0 then
        return require("assert").suite.skip("cc is unavailable")
    end
    local withInclude = '#include "nested.h"\nint hot_closure(void);\n'
    local dir = temporaryProject({
        ["nested.h"] = "/* contributes no declarations */\n",
        ["api.h"] = withInclude,
        ["main.nupp"] = "local api = cheader(\"api.h\", nil, \"preprocess\")\nreturn api.hot_closure\n",
    })
    local sourcePath = dir .. "/main.nupp"
    local fs = require("nupp.compiler.fs")
    local apiPath = fs.canonical(dir .. "/api.h")
    local nestedPath = fs.canonical(dir .. "/nested.h")
    local session = loadedCompilerSession(dir, sourcePath)

    local function isWatched(path)
        for _, input in ipairs(session:watchedInputs()) do
            if input.path == path then
                return true
            end
        end

        return false
    end

    assert(isWatched(nestedPath), "initial include is watched")
    write(apiPath, "int hot_closure(void);\n")
    session:diskChanged(apiPath, 2)
    testAssert.eq(session:prepare({apiPath}).kind, "no-change")
    assert(not isWatched(nestedPath), "removed include leaves the dynamic watch set")
    write(apiPath, withInclude)
    session:diskChanged(apiPath, 2)
    testAssert.eq(session:prepare({apiPath}).kind, "no-change")
    assert(isWatched(nestedPath), "new include joins the dynamic watch set")
end

-- Exercise `nupp run --watch` through the launcher used by this test run.
local HERE = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."
local ROOT = require("nupp.compiler.fs").absolute(HERE .. "/../../..")

local function runCli(nupp, directory, option)
    local process = require("nupp.compiler.process")
    local output = directory .. "/output.txt"
    local errors = directory .. "/errors.txt"
    local argv = {nupp, "run"}
    if option then
        argv[#argv + 1] = option
    end
    argv[#argv + 1] = "main.nupp"
    local command = process.command(argv, {cwd = directory})
    local status = os.execute(command .. " >" .. process.quote(output) .. " 2>" .. process.quote(errors))

    return status, readFile(output):gsub("\r\n", "\n"), readFile(errors)
end

local function runWatch(nupp, directory)
    return runCli(nupp, directory, "--watch")
end

local function watchCommand()
    if os.getenv("NUPP_RUNTIME") == "core" then
        return ROOT .. "/bin/nupp"
    end
    local installed = io.open(ROOT .. "/.nupp/vm-cli/current", "rb")
    if installed then
        installed:close()
    end
    if not installed and not os.getenv("NUPP_VM_CLI_IMAGE") then
        return nil
    end

    return ROOT .. "/bin/nupp"
end

local function withProject(files, callback)
    return callback(temporaryProject(files))
end

local WRITER = [[
return function(path, text)
   local file = assert(io.open(path, "wb"))
   file:write(text)
   file:close()
end
]]

function M.cliWatchCommitsAndKeepsTheLastGoodGeneration()
    local nupp = watchCommand()
    if not nupp then
        return require("assert").suite.skip("--watch needs an installed compiler")
    end

    local function watched(body)
        return table.concat(
            {"local M = {}", "function M.value(): integer", "   " .. body, "end", "return M", "",},
            "\n"
        )
    end

    local versionTwo = string.format("%q", watched("return 2"))
    local rejected = string.format("%q", watched("return \"bad\""))
    local structural = string.format("%q", "local marker: integer = 1\n" .. watched("return 3"))
    withProject(
        {
            ["nupp.lua"] = "return { include = { \"src\" } }\n",
            ["writer.lua"] = WRITER,
            ["src/watched.nupp"] = watched("return 1"),
            [
                "main.nupp"
            ] = table.concat(
                {
                    "local watched = require(\"watched\")",
                    "local write = require(\"writer\")",
                    "debug.reload.poll()",
                    "print(watched.value())",
                    "write(\"src/watched.nupp\", " .. versionTwo .. ")",
                    "debug.reload.poll()",
                    "print(watched.value())",
                    "write(\"src/watched.nupp\", " .. rejected .. ")",
                    "debug.reload.poll()",
                    "print(watched.value())",
                    "write(\"src/watched.nupp\", " .. structural .. ")",
                    "debug.reload.poll()",
                    "print(watched.value())",
                    "",
                },
                "\n"
            ),
        },
        function(dir)
            local status, output, stderr = runWatch(nupp, dir)
            testAssert.eq(status, 0, "nupp run --watch exit status: " .. stderr)
            testAssert.eq(output, "1\n2\n2\n2\n", "watch generation output")
            assert(stderr:find("committed hot generation 2", 1, true), stderr)
            assert(stderr:find("NUPP2002", 1, true), stderr)
            assert(stderr:find("generation 2 remains running", 1, true), stderr)
            assert(stderr:find("NUPP5001", 1, true), stderr)
            assert(stderr:find("top-level structure changed in watched", 1, true), stderr)
        end
    )
end

-- The loop that polls is itself edited: its running call stays on the body it
-- entered, while the function it calls changes underneath it.
function M.cliWatchPatchesUnderARunningLoop()
    local nupp = watchCommand()
    if not nupp then
        return require("assert").suite.skip("--watch needs an installed compiler")
    end

    local function program(message, nextVersion)
        return table.concat(
            {
                "local write = require(\"writer\")",
                "local function message(): string",
                "   return \"" .. message .. "\"",
                "end",
                "local function main(): nil",
                "   for round = 1, 2 do",
                "      debug.reload.poll()",
                "      print(message())",
                "      if round == 1 then",
                "         write(\"main.nupp\", " .. nextVersion .. ")",
                "      end",
                "   end",
                "end",
                "main()",
                "",
            },
            "\n"
        )
    end

    -- The program writes its own next version, in which only the bodies differ.
    local second = program("version two", '""')
    local first = program("version one", string.format("%q", second))
    withProject({["writer.lua"] = WRITER, ["main.nupp"] = first}, function(dir)
        local status, output, stderr = runWatch(nupp, dir)
        testAssert.eq(status, 0, "nupp run --watch exit status: " .. stderr)
        testAssert.eq(output, "version one\nversion two\n", "the edited body runs without a restart")
        assert(stderr:find("committed hot generation 2", 1, true), stderr)
    end)
end

function M.cliWatchReplaysPublishedBodiesForSnapshots()
    local nupp = watchCommand()
    if not nupp then
        return require("assert").suite.skip("--watch needs an installed compiler")
    end

    local function generation(value)
        return ("module watched\nexport function value(): integer return %d end\n"):format(value)
    end

    local program = [[
const watched = require("watched")
const snapshot = require("nupp.snapshot")
const write = require("writer")
local graph = {value = watched.value}
write("src/watched.nupp", %s)
assert(debug.reload.poll().kind == "prepared")
local earlier = snapshot.save(graph)
write("src/watched.nupp", %s)
assert(debug.reload.poll().kind == "prepared")
assert(not pcall(snapshot.load, earlier))
local live = snapshot.load(snapshot.save(graph))
print(live.value())
local saved = snapshot.durable(graph, {
    application = "watch-snapshot",
    version = 1,
    select = function(value: any): any
        local moduleName = "watched"
        return {answer = value.value(), lookup = _G.require(moduleName).value()}
    end
})
local restored = snapshot.loadDurable(saved, {application = "watch-snapshot"})
print(restored.answer)
print(restored.lookup)
]]
    withProject(
        {
            ["nupp.lua"] = "return {include = {\"src\"}}\n",
            ["writer.lua"] = WRITER,
            ["src/watched.nupp"] = generation(1),
            ["main.nupp"] = program:format(string.format("%q", generation(2)), string.format("%q", generation(3))),
        },
        function(dir)
            local status, output, stderr = runWatch(nupp, dir)
            testAssert.eq(status, 0, "snapshot after native reload: " .. stderr)
            testAssert.eq(output, "3\n3\n3\n")
        end
    )
end

function M.cliWorkersUseTheLoadedSourceGeneration()
    local nupp = watchCommand()
    if not nupp then
        return require("assert").suite.skip("source workers need an installed compiler")
    end

    local function generation(offset)
        return (
            [[
module watched
const dependency = require("dependency")
export function value(base: integer): integer
    return base + dependency.value() + %s
end
export function withLiteral(offset: integer): integer
    do local scope = coroutine.scope(1) ;
        return scope:work(10, function(base: integer): integer
            return base + offset + dependency.value()
        end):await()
    end
end
]]
        ):format(offset)
    end

    local work = [[
const watched = require("watched")
do local scope = coroutine.scope(1) ;
    print(scope:work(10, watched.value):await())
end
print(watched.withLiteral(2))
]]
    local files = {
        ["nupp.lua"] = "return {include = {\"src\"}}\n",
        ["writer.lua"] = WRITER,
        ["src/dependency.nupp"] = "module dependency\nexport function value(): integer return 5 end\n",
        ["src/watched.nupp"] = generation(1),
        ["main.nupp"] = work,
    }
    withProject(files, function(dir)
        local status, output, stderr = runCli(nupp, dir)
        testAssert.eq(status, 0, "worker launched from source: " .. stderr)
        testAssert.eq(output, "16\n17\n")
    end)

    files[
        "main.nupp"
    ] = work .. (
        [[
const write = require("writer")
write("src/watched.nupp", %s)
assert(debug.reload.poll().kind == "prepared")
write("src/watched.nupp", %s)
assert(debug.reload.poll().kind ~= "prepared")
do local scope = coroutine.scope(1) ;
    print(scope:work(10, watched.value):await())
end
]]
    ):format(string.format("%q", generation(2)), string.format("%q", generation('"bad"')))
    withProject(files, function(dir)
        local status, output, stderr = runWatch(nupp, dir)
        testAssert.eq(status, 0, "worker launched after native reload: " .. stderr)
        testAssert.eq(output, "16\n17\n17\n")
    end)
end

function M.cliSourceEntryCopiesAWorkerOutline()
    local nupp = watchCommand()
    if not nupp then
        return require("assert").suite.skip("source workers need an installed compiler")
    end
    withProject(
        {
            ["nupp.lua"] = "return {}\n",
            [
                "main.nupp"
            ] = [[
module main
local offset: integer = 6
print("entry")
local function work(inset: integer): integer
    do local scope = coroutine.scope(1) ;
        return scope:work(2, function(value: integer): integer
            return offset + inset + value
        end):await()
    end
end
print(work(3))
]],
        },
        function(dir)
            local status, output, stderr = runCli(nupp, dir)
            testAssert.eq(status, 0, "worker in a source entry: " .. stderr)
            testAssert.eq(output, "entry\n11\n")
            status, output, stderr = runWatch(nupp, dir)
            testAssert.eq(status, 0, "worker in a watched source entry: " .. stderr)
            testAssert.eq(output, "entry\n11\n")
        end
    )
end

function M.cliWatchRequiresRestartForMappedNativeReplacement()
    local nupp = watchCommand()
    if not nupp then
        return require("assert").suite.skip("--watch needs an installed compiler")
    end
    local windows = package.config:sub(1, 1) == "\\"
    if windows or os.execute("cc --version >/dev/null 2>&1") ~= 0 then
        return require("assert").suite.skip("a POSIX C compiler is unavailable")
    end
    local darwin = io.popen("uname -s"):read("*l") == "Darwin"
    withProject(
        {
            ["first.c"] = "int hot_native_value(void) { return 1; }\n",
            ["second.c"] = "int hot_native_value(void) { return 2; }\n",
            ["replace.lua"] = "return function(from, to) assert(os.rename(from, to)) end\n",
        },
        function(dir)
            local extension = darwin and ".dylib" or ".so"
            local current = "mapped/original" .. extension
            local replacement = "mapped/replacement" .. extension
            makeDirectory(dir .. "/mapped")
            local flags = darwin and "-dynamiclib" or "-shared -fPIC"
            assert(
                os.execute(("cc %s -o '%s/%s' '%s/first.c'"):format(flags, dir, current, dir)),
                "compile first library"
            )
            assert(
                os.execute(("cc %s -o '%s/%s' '%s/second.c'"):format(flags, dir, replacement, dir)),
                "compile replacement library"
            )
            write(dir .. "/nupp.lua", ("return { hotreload = { libraries = { mini = %q } } }\n"):format(current))
            write(
                dir .. "/main.nupp",
                table.concat(
                    {
                        "cdef function hot_native_value(): int32 from \"mini\"",
                        "local replace = require(\"replace\")",
                        "debug.reload.poll()",
                        "print(hot_native_value())",
                        ("replace(%q, %q)"):format(replacement, current),
                        "print(debug.reload.poll().kind)",
                        "",
                    },
                    "\n"
                )
            )
            local status, output, stderr = runWatch(nupp, dir)
            testAssert.eq(status, 0, "native watch exit status: " .. stderr)
            testAssert.eq(output, "1\nrestart-required\n")
            assert(stderr:find("native artifact for mini at", 1, true), stderr)
        end
    )
end

-- A session points the core compiler at its project, a watching run replaces
-- `debug.reload` and is opened from inside its project, and each project is a
-- directory; none of that may outlive the case that did it.
for name, case in pairs(M) do
    M[name] = function()
        local environment = compiler.environmentInUse()
        local ok, problem = xpcall(case, debug.traceback)
        for index = #opened, 1, -1 do
            opened[index].finish()
            opened[index] = nil
        end
        leave()
        compiler.useEnvironment(environment)
        for index = #projects, 1, -1 do
            os.remove(projects[index], true)
            projects[index] = nil
        end
        if not ok then
            error(problem, 0)
        end

        return problem
    end
end

return M
